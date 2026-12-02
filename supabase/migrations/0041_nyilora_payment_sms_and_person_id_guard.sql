-- Run once in Nyilora's Supabase SQL Editor before deploying the website.
-- Existing repayments, loan balances and sent SMS are not changed.
begin;

alter table public.loan_repayments
  add column if not exists sms_balance_after numeric(16,2);
alter table public.nyilora_sms_wallets
  add column if not exists balance_guard_activated_at timestamptz not null default now();

-- A client or guarantor ID can occur only once within its own business.
-- Historical records without a guarantor ID remain unchanged until staff
-- enter the missing ID from the original document.
create index if not exists nyilora_client_person_id_lookup_idx
  on public.loan_clients (business_id,
    (nullif(regexp_replace(upper(coalesce(id_number,'')), '[^A-Z0-9]', '', 'g'),'')));
create index if not exists nyilora_guarantor_person_id_lookup_idx
  on public.loan_clients (business_id,
    (nullif(regexp_replace(upper(coalesce(guarantor_id_number,'')), '[^A-Z0-9]', '', 'g'),'')));

create or replace function public.nyilora_block_duplicate_person_ids()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_client_id text;
  v_guarantor_id text;
  v_check_client boolean;
  v_check_guarantor boolean;
begin
  if tg_op = 'INSERT' then
    v_check_client := true;
    v_check_guarantor := true;
  else
    v_check_client := new.business_id is distinct from old.business_id
      or new.id_number is distinct from old.id_number;
    v_check_guarantor := new.business_id is distinct from old.business_id
      or new.guarantor_id_number is distinct from old.guarantor_id_number;
    if not v_check_client and not v_check_guarantor then return new; end if;
  end if;

  v_client_id := nullif(pg_catalog.regexp_replace(pg_catalog.upper(coalesce(new.id_number,'')), '[^A-Z0-9]', '', 'g'),'');
  v_guarantor_id := nullif(pg_catalog.regexp_replace(pg_catalog.upper(coalesce(new.guarantor_id_number,'')), '[^A-Z0-9]', '', 'g'),'');
  if tg_op='INSERT' and (nullif(pg_catalog.btrim(coalesce(new.guarantor_name,'')),'') is not null
      or nullif(pg_catalog.btrim(coalesce(new.guarantor_phone,'')),'') is not null)
      and v_guarantor_id is null then
    raise exception 'Guarantor National ID is required';
  end if;
  if v_client_id is not null and v_client_id = v_guarantor_id then
    raise exception using errcode='23505', message='Client and guarantor cannot have the same National ID';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext(new.business_id), 20261202);

  if v_check_client and v_client_id is not null and exists (
    select 1 from public.loan_clients c
    where c.business_id=new.business_id and c.id is distinct from new.id
      and (nullif(pg_catalog.regexp_replace(pg_catalog.upper(coalesce(c.id_number,'')), '[^A-Z0-9]', '', 'g'),'')=v_client_id
        or nullif(pg_catalog.regexp_replace(pg_catalog.upper(coalesce(c.guarantor_id_number,'')), '[^A-Z0-9]', '', 'g'),'')=v_client_id)
  ) then
    raise exception using errcode='23505', message='This National ID is already registered as a client or guarantor';
  end if;

  if v_check_guarantor and v_guarantor_id is not null and exists (
    select 1 from public.loan_clients c
    where c.business_id=new.business_id and c.id is distinct from new.id
      and (nullif(pg_catalog.regexp_replace(pg_catalog.upper(coalesce(c.id_number,'')), '[^A-Z0-9]', '', 'g'),'')=v_guarantor_id
        or nullif(pg_catalog.regexp_replace(pg_catalog.upper(coalesce(c.guarantor_id_number,'')), '[^A-Z0-9]', '', 'g'),'')=v_guarantor_id)
  ) then
    raise exception using errcode='23505', message='This National ID is already registered as a client or guarantor';
  end if;
  return new;
end $$;

revoke all on function public.nyilora_block_duplicate_person_ids() from public,anon,authenticated;
drop trigger if exists trg_nyilora_block_duplicate_person_ids on public.loan_clients;
create trigger trg_nyilora_block_duplicate_person_ids
before insert or update of business_id,id_number,guarantor_id_number on public.loan_clients
for each row execute function public.nyilora_block_duplicate_person_ids();

-- Stamp the final balance in the same transaction as the loan update.
-- If two recent repayments could match, leave the SMS queued for review.
create or replace function public.nyilora_stamp_repayment_sms_balance()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_paid_delta numeric(16,2);
  v_candidates uuid[];
begin
  v_paid_delta := pg_catalog.round(coalesce(new.total_paid,0)::numeric - coalesce(old.total_paid,0)::numeric,2);
  if v_paid_delta<=0 or new.outstanding_balance is null or new.outstanding_balance<0 then return new; end if;
  select pg_catalog.array_agg(candidate.id) into v_candidates from (
    select r.id from public.loan_repayments r
    join public.nyilora_sms_outbox o on o.repayment_id=r.id and o.business_id=r.business_id
    where r.loan_id=new.id and r.business_id=new.business_id
      and r.sms_balance_after is null
      and r.created_at>=pg_catalog.now()-interval '10 minutes'
      and pg_catalog.abs(coalesce(r.loan_portion,0)::numeric-v_paid_delta)<=0.01
      and o.status in ('queued','blocked_no_credit','failed')
    order by r.created_at desc limit 2
  ) candidate;
  if pg_catalog.cardinality(v_candidates)=1 then
    update public.loan_repayments
    set sms_balance_after=pg_catalog.round(new.outstanding_balance::numeric,2)
    where id=v_candidates[1] and sms_balance_after is null;
  end if;
  return new;
end $$;

revoke all on function public.nyilora_stamp_repayment_sms_balance() from public,anon,authenticated;
drop trigger if exists trg_nyilora_stamp_repayment_sms_balance on public.loans;
create trigger trg_nyilora_stamp_repayment_sms_balance
after update of total_paid,outstanding_balance on public.loans
for each row execute function public.nyilora_stamp_repayment_sms_balance();

-- The queue may calculate an initial preview, but a new payment cannot be
-- reserved or sent until its final balance has been saved.
create or replace function public.nyilora_claim_repayment_sms(p_repayment_id uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare
  v_row public.nyilora_sms_outbox;
  v_repayment public.loan_repayments;
  v_loan public.loans;
  v_company text;
  v_cutover timestamptz;
begin
  select * into v_row from public.nyilora_sms_outbox
    where repayment_id=p_repayment_id for update;
  if v_row.id is null then return jsonb_build_object('ok',false,'code','not_queued'); end if;
  if v_row.status in ('queued','failed','blocked_no_credit') then
    select * into v_repayment from public.loan_repayments
      where id=p_repayment_id and business_id=v_row.business_id;
    select * into v_loan from public.loans
      where id=v_row.loan_id and business_id=v_row.business_id;
    select balance_guard_activated_at into v_cutover from public.nyilora_sms_wallets
      where business_id=v_row.business_id;
    if v_repayment.id is null or v_loan.id is null then
      return jsonb_build_object('ok',false,'code','missing_link');
    end if;
    if v_repayment.created_at>=v_cutover and coalesce(v_repayment.loan_portion,0)>0
       and v_repayment.sms_balance_after is null then
      return jsonb_build_object('ok',false,'code','balance_pending','outbox_id',v_row.id);
    end if;
    select company_name into v_company from public.loan_settings where business_id=v_row.business_id;
    if v_repayment.sms_balance_after is not null then
      update public.nyilora_sms_outbox
      set message=public.nyilora_repayment_sms_text(v_row.client_name,
        v_repayment.amount,v_loan.loan_no,v_repayment.receipt_no,
        v_repayment.sms_balance_after,v_company)
      where id=v_row.id;
    elsif v_repayment.created_at<v_cutover
      and v_loan.updated_at>=v_repayment.created_at
      and v_loan.updated_at<=v_repayment.created_at+interval '2 minutes'
      and not exists(select 1 from public.loan_repayments later
        where later.loan_id=v_repayment.loan_id and later.business_id=v_repayment.business_id
          and (later.created_at,later.id)>(v_repayment.created_at,v_repayment.id)) then
      update public.nyilora_sms_outbox
      set message=public.nyilora_repayment_sms_text(v_row.client_name,
        v_repayment.amount,v_loan.loan_no,v_repayment.receipt_no,
        v_loan.outstanding_balance,v_company)
      where id=v_row.id;
    end if;
  end if;
  return public.nyilora_reserve_sms(v_row.id);
end $$;

revoke all on function public.nyilora_claim_repayment_sms(uuid) from public,anon,authenticated;
grant execute on function public.nyilora_claim_repayment_sms(uuid) to service_role;
notify pgrst,'reload schema';
commit;

select
  exists(select 1 from pg_trigger where tgname='trg_nyilora_block_duplicate_person_ids' and not tgisinternal) as person_id_guard_present,
  exists(select 1 from pg_trigger where tgname='trg_nyilora_stamp_repayment_sms_balance' and not tgisinternal) as sms_balance_trigger_present,
  exists(select 1 from information_schema.columns where table_schema='public' and table_name='loan_repayments' and column_name='sms_balance_after') as sms_balance_column_present;
