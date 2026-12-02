-- Match one already received suspense payment to one client's open fees.
-- This creates no loan repayment and never changes a loan's outstanding balance.
begin;

create table if not exists public.nyilora_suspense_fee_matches (
  id uuid primary key default gen_random_uuid(),
  business_id text not null,
  branch_id uuid not null references public.nyilora_branches(id),
  source_type text not null check (source_type in ('mpesa','unmatched')),
  source_id uuid not null,
  client_id uuid not null references public.loan_clients(id),
  payment_reference text not null,
  amount numeric(16,2) not null check (amount>0),
  matched_by uuid not null references public.loan_staff(id),
  matched_at timestamptz not null default now(),
  unique (business_id,source_type,source_id)
);
create unique index if not exists nyilora_suspense_fee_reference_once
  on public.nyilora_suspense_fee_matches (business_id,upper(payment_reference));

create table if not exists public.nyilora_suspense_fee_allocations (
  id uuid primary key default gen_random_uuid(),
  business_id text not null,
  branch_id uuid not null references public.nyilora_branches(id),
  match_id uuid not null references public.nyilora_suspense_fee_matches(id),
  charge_id uuid not null references public.nyilora_charges(id),
  amount numeric(16,2) not null check (amount>0),
  unique (match_id,charge_id)
);
create index if not exists nyilora_suspense_fee_allocations_charge
  on public.nyilora_suspense_fee_allocations (business_id,charge_id);

alter table public.nyilora_suspense_fee_matches enable row level security;
alter table public.nyilora_suspense_fee_allocations enable row level security;
revoke all on public.nyilora_suspense_fee_matches,public.nyilora_suspense_fee_allocations from anon,authenticated;
create policy nyilora_suspense_fee_matches_read on public.nyilora_suspense_fee_matches
  for select to authenticated using (
    business_id=public.nyilora_current_business_id()
    and (public.nyilora_has_role('admin') or public.nyilora_has_role('branch_manager')
      or public.nyilora_has_role('cashier')));
create policy nyilora_suspense_fee_allocations_read on public.nyilora_suspense_fee_allocations
  for select to authenticated using (
    business_id=public.nyilora_current_business_id()
    and (public.nyilora_has_role('admin') or public.nyilora_has_role('branch_manager')
      or public.nyilora_has_role('cashier')));
grant select on public.nyilora_suspense_fee_matches,public.nyilora_suspense_fee_allocations to authenticated;

-- A fee-matched receipt cannot later be inserted as a loan repayment.
create or replace function public.nyilora_block_repayment_of_fee_match()
returns trigger language plpgsql security definer set search_path=public as $$
declare v_reference text;
begin
  v_reference:=upper(trim(coalesce(new.payment_reference,'')));
  if v_reference='' then return new; end if;
  perform pg_advisory_xact_lock(hashtext(new.business_id||':'||v_reference));
  if exists(select 1 from public.nyilora_suspense_fee_matches m
    where m.business_id=new.business_id and upper(m.payment_reference)=v_reference) then
    raise exception 'This receipt has already been matched to registration or processing fees';
  end if;
  return new;
end $$;
drop trigger if exists nyilora_block_repayment_of_fee_match_trg on public.loan_repayments;
create trigger nyilora_block_repayment_of_fee_match_trg
before insert on public.loan_repayments for each row
execute function public.nyilora_block_repayment_of_fee_match();
revoke all on function public.nyilora_block_repayment_of_fee_match() from public,anon,authenticated;

create or replace function public.nyilora_match_suspense_to_fees(
  p_source_type text,p_source_id uuid,p_client_id uuid,p_allocations jsonb,
  p_payment_method text default 'mpesa'
) returns jsonb language plpgsql security definer set search_path=public as $$
declare
  v_actor public.loan_staff%rowtype;
  v_queue public.mpesa_callback_queue%rowtype;
  v_manual public.unmatched_payments%rowtype;
  v_client public.loan_clients%rowtype;
  v_charge public.nyilora_charges%rowtype;
  v_item jsonb;
  v_match uuid;
  v_allocation uuid;
  v_reference text;
  v_amount numeric(16,2);
  v_alloc_amount numeric(16,2);
  v_sum numeric(16,2):=0;
  v_count integer:=0;
  v_has_callback_journal boolean:=false;
  v_business text;
  v_branch uuid;
  v_source_id uuid;
  v_entry_date date;
  v_cash_code text;
  v_cash_name text;
begin
  v_actor:=public.nyilora_current_staff();
  if v_actor.id is null or not (public.nyilora_has_role('admin')
    or public.nyilora_has_role('branch_manager') or public.nyilora_has_role('cashier')) then
    raise exception 'Suspense matching permission required' using errcode='42501';
  end if;
  v_business:=v_actor.business_id;
  v_branch:=v_actor.branch_id;
  if p_source_id is null or p_client_id is null or p_source_type not in ('mpesa','unmatched')
    or jsonb_typeof(p_allocations) is distinct from 'array'
    or jsonb_array_length(p_allocations) not between 1 and 10 then
    raise exception 'Choose a suspense payment, client and up to ten fee allocations';
  end if;
  select * into v_client from public.loan_clients
    where id=p_client_id and business_id=v_business and branch_id=v_branch;
  if v_client.id is null then raise exception 'Client is outside your business or branch'; end if;

  if p_source_type='mpesa' then
    select * into v_queue from public.mpesa_callback_queue
      where id=p_source_id and business_id=v_business and branch_id=v_branch for update;
    if v_queue.id is null or v_queue.confirmed or v_queue.dismissed
      or v_queue.resolved_to_equity or v_queue.repayment_id is not null then
      raise exception 'M-Pesa payment is no longer open in Suspense';
    end if;
    v_reference:=upper(trim(v_queue.trans_id));
    v_amount:=round(v_queue.trans_amount,2);
    v_source_id:=v_queue.id;
  else
    select * into v_manual from public.unmatched_payments
      where id=p_source_id and business_id=v_business and branch_id=v_branch for update;
    if v_manual.id is null or v_manual.resolved or v_manual.dismissed
      or v_manual.repayment_id is not null then
      raise exception 'Payment is no longer open in Suspense';
    end if;
    v_reference:=upper(trim(v_manual.mpesa_reference));
    v_amount:=round(v_manual.amount,2);
    select * into v_queue from public.mpesa_callback_queue
      where business_id=v_business and branch_id=v_branch
        and upper(trans_id)=v_reference for update;
    if v_queue.id is not null then
      if v_queue.confirmed or v_queue.dismissed or v_queue.resolved_to_equity
        or v_queue.repayment_id is not null or abs(v_queue.trans_amount-v_amount)>0.01 then
        raise exception 'Linked M-Pesa callback requires separate review';
      end if;
      v_source_id:=v_queue.id;
    end if;
  end if;
  if v_amount<=0 or length(v_reference)<4 then
    raise exception 'Invalid suspense amount or payment reference';
  end if;
  perform pg_advisory_xact_lock(hashtext(v_business||':'||v_reference));
  if p_source_type='mpesa' or v_queue.id is not null then
    v_cash_code:='1010'; v_cash_name:='M-Pesa';
  else
    v_cash_code:=public.nyilora_cash_account(lower(coalesce(p_payment_method,'')));
    v_cash_name:=case v_cash_code when '1000' then 'Cash'
      when '1010' then 'M-Pesa' when '1020' then 'Bank' end;
    if v_cash_code is null then raise exception 'Choose cash, M-Pesa or bank'; end if;
  end if;
  if exists (select 1 from public.loan_repayments r
      where r.business_id=v_business and
        (upper(r.payment_reference)=v_reference or upper(r.receipt_no)=v_reference))
    or exists (select 1 from public.nyilora_charge_receipts r
      where r.business_id=v_business and upper(r.payment_reference)=v_reference)
    or exists (select 1 from public.nyilora_suspense_fee_matches m
      where m.business_id=v_business and upper(m.payment_reference)=v_reference) then
    raise exception 'This payment reference was already allocated';
  end if;

  if v_source_id is not null then
    select exists(select 1 from public.nyilora_accounting_entries e
      where e.business_id=v_business and e.source_table='mpesa_callback_queue'
        and e.source_id=v_source_id::text and e.entry_key='suspense_liability')
    into v_has_callback_journal;
  end if;
  v_entry_date:=(now() at time zone 'Africa/Nairobi')::date;
  insert into public.nyilora_suspense_fee_matches
    (business_id,branch_id,source_type,source_id,client_id,payment_reference,amount,matched_by)
  values (v_business,v_branch,p_source_type,p_source_id,p_client_id,v_reference,v_amount,v_actor.id)
  returning id into v_match;

  for v_item in select value from jsonb_array_elements(p_allocations) loop
    if (v_item->>'charge_id') is null or (v_item->>'amount') is null then
      raise exception 'Each allocation requires a charge and amount';
    end if;
    v_alloc_amount:=(v_item->>'amount')::numeric;
    if v_alloc_amount<=0 or round(v_alloc_amount,2)<>v_alloc_amount then
      raise exception 'Fee allocations must be positive amounts with two decimal places';
    end if;
    select * into v_charge from public.nyilora_charges
      where id=(v_item->>'charge_id')::uuid and business_id=v_business
        and branch_id=v_branch and client_id=p_client_id for update;
    if v_charge.id is null or v_charge.charge_type not in ('processing_fee','registration_fee')
      or v_charge.status not in ('pending','partially_paid')
      or v_alloc_amount>v_charge.amount-v_charge.amount_paid then
      raise exception 'Selected fee is unavailable or its unpaid amount is smaller';
    end if;
    insert into public.nyilora_suspense_fee_allocations
      (business_id,branch_id,match_id,charge_id,amount)
    values (v_business,v_branch,v_match,v_charge.id,v_alloc_amount)
    returning id into v_allocation;
    update public.nyilora_charges set amount_paid=amount_paid+v_alloc_amount,
      status=case when amount_paid+v_alloc_amount=amount then 'paid' else 'partially_paid' end,
      settled_at=case when amount_paid+v_alloc_amount=amount then now() else null end,
      settled_by=v_actor.id,settlement_note='Suspense '||v_reference,updated_at=now()
    where id=v_charge.id;
    if v_charge.loan_id is not null then
      if v_charge.charge_type='processing_fee' then
        update public.loans set processing_fee_paid=least(processing_fee,
          greatest(coalesce(processing_fee_paid,0),v_charge.amount_paid+v_alloc_amount)),updated_at=now()
        where id=v_charge.loan_id and business_id=v_business and branch_id=v_branch
          and client_id=p_client_id;
      else
        update public.loans set registration_fee_paid=least(registration_fee_due,
          greatest(coalesce(registration_fee_paid,0),v_charge.amount_paid+v_alloc_amount)),updated_at=now()
        where id=v_charge.loan_id and business_id=v_business and branch_id=v_branch
          and client_id=p_client_id;
      end if;
    end if;
    insert into public.nyilora_accounting_entries
      (business_id,branch_id,entry_date,account_code,account_name,account_type,debit,credit,
       description,source_table,source_id,entry_key,loan_id,created_by)
    values
      (v_business,v_branch,v_entry_date,
        case when v_has_callback_journal then '2200' else v_cash_code end,
        case when v_has_callback_journal then 'Suspense' else v_cash_name end,
        case when v_has_callback_journal then 'liability' else 'asset' end,
        v_alloc_amount,0,'Suspense fee match '||v_reference,
        'nyilora_suspense_fee_allocations',v_allocation::text,'payment_applied',v_charge.loan_id,v_actor.id),
      (v_business,v_branch,v_entry_date,'1150','Client Charges Receivable','asset',
        0,v_alloc_amount,'Suspense fee match '||v_reference,
        'nyilora_suspense_fee_allocations',v_allocation::text,'fee_receivable_cleared',v_charge.loan_id,v_actor.id);
    v_sum:=v_sum+v_alloc_amount;
    v_count:=v_count+1;
  end loop;
  if v_sum<>v_amount then
    raise exception 'Allocate the full KES % to fees (allocated KES %)',v_amount,v_sum;
  end if;
  if v_queue.id is not null then
    update public.mpesa_callback_queue set confirmed=true,updated_at=now()
      where id=v_queue.id;
  end if;
  update public.unmatched_payments set resolved=true,resolved_at=now()
    where business_id=v_business and branch_id=v_branch and
      (id=case when p_source_type='unmatched' then p_source_id else null end
        or upper(mpesa_reference)=v_reference) and not resolved;
  insert into public.nyilora_domain_audit
    (business_id,branch_id,actor_staff_id,action,entity_type,entity_id,new_value)
  values (v_business,v_branch,v_actor.id,'suspense_matched_to_fees',
    'nyilora_suspense_fee_matches',v_match::text,
    jsonb_build_object('reference',v_reference,'amount',v_amount,'client_id',p_client_id,
      'fee_count',v_count,'loan_balance_changed',false));
  return jsonb_build_object('ok',true,'match_id',v_match,'amount',v_amount,
    'fee_count',v_count,'loan_balance_changed',false);
end $$;

revoke all on function public.nyilora_match_suspense_to_fees(text,uuid,uuid,jsonb,text)
  from public,anon,authenticated;
grant execute on function public.nyilora_match_suspense_to_fees(text,uuid,uuid,jsonb,text)
  to authenticated;
notify pgrst,'reload schema';
commit;
