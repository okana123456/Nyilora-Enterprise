-- Run once in Nyilora's Supabase SQL Editor after migrations 0028 and 0042.
-- Repairs charge settlement for every isolated Nyilora company. No fee is
-- marked paid by this migration; staff must verify an earlier payment first.
begin;

create or replace function public.nyilora_can_adjust_charges()
returns boolean language sql stable security definer set search_path=public as $$
  select public.nyilora_has_role('admin') or coalesce((
    select p.adjust_charges_excess from public.nyilora_staff_permissions p
    where p.staff_id=public.nyilora_staff_id()
      and p.business_id=public.nyilora_current_business_id()
  ),false)
$$;

drop policy if exists nyilora_charge_receipt_read on public.nyilora_charge_receipts;
create policy nyilora_charge_receipt_read on public.nyilora_charge_receipts
  for select to authenticated
  using (business_id=public.nyilora_current_business_id()
    and public.nyilora_can_adjust_charges());

create or replace function public.nyilora_settle_charge(
  p_charge_id uuid,p_action text,p_note text,p_method text default 'cash'
) returns jsonb language plpgsql security definer set search_path=public as $$
declare
  v_actor public.loan_staff;
  v_charge public.nyilora_charges;
  v_remaining numeric(16,2);
  v_code text; v_name text; v_income_code text; v_income_name text;
  v_receipt uuid; v_ref text; v_source text; v_method text;
begin
  v_actor:=public.nyilora_current_staff();
  if v_actor.id is null or not public.nyilora_can_adjust_charges() then
    raise exception 'Charges & Excess permission required' using errcode='42501';
  end if;
  if p_action is null or p_action not in ('paid','waived') then
    raise exception 'Choose paid or waived';
  end if;
  v_ref:=upper(trim(coalesce(p_note,'')));
  if length(v_ref)<4 then raise exception 'Enter a payment reference or waiver reason'; end if;
  v_method:=lower(trim(coalesce(p_method,'')));

  select * into v_charge from public.nyilora_charges
  where id=p_charge_id and business_id=v_actor.business_id for update;
  if v_charge.id is null or v_charge.status not in ('pending','partially_paid') then
    raise exception 'Open charge not found';
  end if;
  v_remaining:=round(v_charge.amount-v_charge.amount_paid,2);
  if v_remaining<=0 then raise exception 'Charge has no unpaid balance'; end if;

  if p_action='paid' then
    v_code:=public.nyilora_cash_account(v_method);
    if v_code is null then raise exception 'Choose cash, M-Pesa or bank'; end if;
    if exists(select 1 from public.nyilora_charge_receipts cr
        where cr.business_id=v_actor.business_id and upper(cr.payment_reference)=v_ref)
      or exists(select 1 from public.loan_repayments r
        where r.business_id=v_actor.business_id
          and (upper(r.payment_reference)=v_ref or upper(r.receipt_no)=v_ref))
      or exists(select 1 from public.mpesa_callback_queue q
        where q.business_id=v_actor.business_id and upper(q.trans_id)=v_ref)
      or exists(select 1 from public.unmatched_payments u
        where u.business_id=v_actor.business_id and upper(u.mpesa_reference)=v_ref)
    then raise exception 'This reference is already recorded. Match its existing payment instead of recording new income';
    end if;
    v_name:=case v_code when '1010' then 'M-Pesa' when '1020' then 'Bank' else 'Cash' end;
    insert into public.nyilora_charge_receipts
      (business_id,branch_id,charge_id,amount,payment_method,payment_reference,recorded_by)
    values(v_actor.business_id,v_charge.branch_id,v_charge.id,v_remaining,v_method,v_ref,v_actor.id)
    returning id into v_receipt;
    update public.nyilora_charges set amount_paid=amount,status='paid',settled_at=now(),
      settled_by=v_actor.id,settlement_note=v_ref,updated_at=now()
    where id=v_charge.id and business_id=v_actor.business_id;
    if v_charge.charge_type='processing_fee' and v_charge.loan_id is not null then
      update public.loans set processing_fee_paid=least(processing_fee,
        greatest(coalesce(processing_fee_paid,0),v_charge.amount)),updated_at=now()
      where id=v_charge.loan_id and business_id=v_actor.business_id;
    end if;
    insert into public.nyilora_accounting_entries
      (business_id,branch_id,entry_date,account_code,account_name,account_type,debit,credit,
       description,source_table,source_id,entry_key,loan_id,created_by)
    values
      (v_actor.business_id,v_charge.branch_id,(now() at time zone 'Africa/Nairobi')::date,
        v_code,v_name,'asset',v_remaining,0,
        'Charge payment '||v_ref,'nyilora_charge_receipts',v_receipt::text,'cash_received',
        v_charge.loan_id,v_actor.id),
      (v_actor.business_id,v_charge.branch_id,(now() at time zone 'Africa/Nairobi')::date,
        '1150','Client Charges Receivable','asset',0,v_remaining,
        'Charge payment '||v_ref,'nyilora_charge_receipts',v_receipt::text,'charge_receivable',
        v_charge.loan_id,v_actor.id);
    v_source:=v_receipt::text;
  else
    v_income_code:=case v_charge.charge_type when 'processing_fee' then '4020'
      when 'registration_fee' then '4030' when 'penalty' then '4010' else '4040' end;
    v_income_name:=case v_charge.charge_type when 'processing_fee' then 'Processing Fee Income'
      when 'registration_fee' then 'Registration Fee Income'
      when 'penalty' then 'Penalty Income' else 'Other Charges Income' end;
    update public.nyilora_charges set status='waived',settled_at=now(),
      settled_by=v_actor.id,settlement_note=v_ref,updated_at=now()
    where id=v_charge.id and business_id=v_actor.business_id;
    insert into public.nyilora_accounting_entries
      (business_id,branch_id,entry_date,account_code,account_name,account_type,debit,credit,
       description,source_table,source_id,entry_key,loan_id,created_by)
    values
      (v_actor.business_id,v_charge.branch_id,(now() at time zone 'Africa/Nairobi')::date,
        v_income_code,v_income_name,'income',v_remaining,0,
        'Charge waived '||v_ref,'nyilora_charges',v_charge.id::text,'waiver_income_reversal',
        v_charge.loan_id,v_actor.id),
      (v_actor.business_id,v_charge.branch_id,(now() at time zone 'Africa/Nairobi')::date,
        '1150','Client Charges Receivable','asset',0,v_remaining,
        'Charge waived '||v_ref,'nyilora_charges',v_charge.id::text,'waiver_receivable_reversal',
        v_charge.loan_id,v_actor.id);
    v_source:=v_charge.id::text;
  end if;
  insert into public.nyilora_domain_audit
    (business_id,branch_id,actor_staff_id,action,entity_type,entity_id,new_value)
  values(v_actor.business_id,v_charge.branch_id,v_actor.id,'charge_'||p_action,
    'nyilora_charges',v_charge.id::text,
    jsonb_build_object('amount',v_remaining,'method',case when p_action='paid' then v_method else null end,
      'reference_or_reason',v_ref,'source_id',v_source));
  return jsonb_build_object('ok',true,'status',p_action,'amount',v_remaining,'receipt_id',v_receipt);
end $$;

revoke all on function public.nyilora_settle_charge(uuid,text,text,text) from public,anon;
grant execute on function public.nyilora_settle_charge(uuid,text,text,text) to authenticated;
notify pgrst,'reload schema';
commit;

select 'tenant_aware_fee_settlement_ready' as check_name,
  pg_get_functiondef('public.nyilora_settle_charge(uuid,text,text,text)'::regprocedure)
    like '%v_actor.business_id%' as result;
