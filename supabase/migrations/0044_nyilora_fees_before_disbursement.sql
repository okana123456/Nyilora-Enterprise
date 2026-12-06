-- Run in Nyilora only, after 0043. Existing loans and payments are unchanged.
-- Opening an approved application prepares its charges; a new loan cannot be
-- inserted until its processing fee and, on a first loan, registration fee are paid.
begin;

alter table public.nyilora_charges
  add column if not exists application_id uuid references public.loan_applications(id);
create unique index if not exists nyilora_processing_charge_per_application
  on public.nyilora_charges(application_id)
  where charge_type='processing_fee' and source='system' and application_id is not null;

create or replace function public.nyilora_prepare_disbursement_fees(p_application_id uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare
  v_actor public.loan_staff%rowtype;
  v_app public.loan_applications%rowtype;
  v_prior_loan boolean;
  v_processing public.nyilora_charges%rowtype;
  v_registration public.nyilora_charges%rowtype;
begin
  v_actor:=public.nyilora_current_staff();
  if v_actor.id is null or not (public.nyilora_has_role('admin')
    or public.nyilora_has_role('branch_manager') or public.nyilora_has_role('loan_officer')) then
    raise exception 'A lending staff login is required' using errcode='42501';
  end if;
  select * into v_app from public.loan_applications
    where id=p_application_id and business_id=v_actor.business_id
      and branch_id=v_actor.branch_id for update;
  if v_app.id is null or v_app.status<>'approved' then
    raise exception 'An approved application in your branch is required';
  end if;
  if not exists(select 1 from public.loan_clients c where c.id=v_app.client_id
    and c.business_id=v_actor.business_id and c.branch_id=v_app.branch_id) then
    raise exception 'The application client is outside your branch';
  end if;
  if exists(select 1 from public.loans l where l.business_id=v_actor.business_id
    and l.application_id=v_app.id) then
    raise exception 'This application already has a loan';
  end if;
  perform pg_advisory_xact_lock(hashtext(v_actor.business_id||':'||v_app.client_id::text||':fees'));
  select exists(select 1 from public.loans l where l.business_id=v_actor.business_id
    and l.client_id=v_app.client_id) into v_prior_loan;

  select * into v_processing from public.nyilora_charges c
    where c.business_id=v_actor.business_id and c.application_id=v_app.id
      and c.charge_type='processing_fee' and c.source='system' for update;
  if v_processing.id is null then
    insert into public.nyilora_charges
      (business_id,branch_id,client_id,application_id,charge_type,description,
       amount,amount_paid,status,source,charge_date,created_by)
    values (v_actor.business_id,v_app.branch_id,v_app.client_id,v_app.id,
      'processing_fee','Processing fee for application '||v_app.application_no,
      500,0,'pending','system',(now() at time zone 'Africa/Nairobi')::date,v_actor.id)
    returning * into v_processing;
  end if;
  if v_processing.client_id<>v_app.client_id or v_processing.branch_id<>v_app.branch_id
    or v_processing.amount<>500 then
    raise exception 'Processing charge does not match this application';
  end if;

  if not v_prior_loan then
    select * into v_registration from public.nyilora_charges c
      where c.business_id=v_actor.business_id and c.client_id=v_app.client_id
        and c.charge_type='registration_fee' and c.source='system'
      order by c.created_at limit 1 for update;
    if v_registration.id is null then
      insert into public.nyilora_charges
        (business_id,branch_id,client_id,charge_type,description,
         amount,amount_paid,status,source,charge_date,created_by)
      values (v_actor.business_id,v_app.branch_id,v_app.client_id,
        'registration_fee','One-time client registration fee',
        200,0,'pending','system',(now() at time zone 'Africa/Nairobi')::date,v_actor.id)
      returning * into v_registration;
    end if;
  end if;
  return jsonb_build_object(
    'processing_due',case when v_processing.status='paid' and v_processing.amount_paid=v_processing.amount
      then 0 else greatest(v_processing.amount-v_processing.amount_paid,0) end,
    'registration_due',case when v_registration.id is null or
      (v_registration.status='paid' and v_registration.amount_paid=v_registration.amount)
      then 0 else greatest(v_registration.amount-v_registration.amount_paid,0) end,
    'processing_status',v_processing.status,
    'registration_status',coalesce(v_registration.status,'not_required'));
end $$;
revoke all on function public.nyilora_prepare_disbursement_fees(uuid) from public,anon;
grant execute on function public.nyilora_prepare_disbursement_fees(uuid) to authenticated;

create or replace function public.nyilora_require_paid_fees_before_loan()
returns trigger language plpgsql security definer set search_path=public as $$
declare v_app public.loan_applications%rowtype; v_prior_loan boolean;
begin
  if new.application_id is null then
    raise exception 'An approved application is required before disbursement';
  end if;
  select * into v_app from public.loan_applications
    where id=new.application_id and business_id=new.business_id
      and client_id=new.client_id and branch_id=new.branch_id;
  -- Historic spreadsheet imports are records of past disbursements, not a
  -- request to release money today. Only an admin can import a past date.
  if v_app.id is not null and v_app.status='disbursed'
    and v_app.application_no like '%-IMP-APP-%'
    and new.disbursement_date<(now() at time zone 'Africa/Nairobi')::date
    and public.nyilora_has_role('admin') then
    return new;
  end if;
  if v_app.id is null or v_app.status<>'approved' then
    raise exception 'The loan must match an approved application';
  end if;
  if exists(select 1 from public.loans l where l.business_id=new.business_id
    and l.application_id=new.application_id) then
    raise exception 'This application already has a loan';
  end if;
  if not exists(select 1 from public.nyilora_charges c
    where c.business_id=new.business_id and c.branch_id=new.branch_id
      and c.client_id=new.client_id and c.application_id=new.application_id
      and c.charge_type='processing_fee' and c.source='system'
      and c.amount=500 and c.amount_paid=500 and c.status='paid') then
    raise exception 'Pay the KES 500 processing fee before disbursement';
  end if;
  select exists(select 1 from public.loans l where l.business_id=new.business_id
    and l.client_id=new.client_id) into v_prior_loan;
  if not v_prior_loan and not exists(select 1 from public.nyilora_charges c
    where c.business_id=new.business_id and c.branch_id=new.branch_id
      and c.client_id=new.client_id and c.charge_type='registration_fee'
      and c.source='system' and c.amount=200 and c.amount_paid=200 and c.status='paid') then
    raise exception 'Pay the KES 200 registration fee before the first disbursement';
  end if;
  return new;
end $$;
drop trigger if exists nyilora_require_paid_fees_before_loan_trg on public.loans;
create trigger nyilora_require_paid_fees_before_loan_trg before insert on public.loans
  for each row execute function public.nyilora_require_paid_fees_before_loan();
revoke all on function public.nyilora_require_paid_fees_before_loan() from public,anon,authenticated;

create or replace function public.nyilora_link_prepaid_fees_to_loan()
returns trigger language plpgsql security definer set search_path=public as $$
begin
  update public.nyilora_charges set loan_id=new.id,updated_at=now()
    where business_id=new.business_id and branch_id=new.branch_id
      and client_id=new.client_id and application_id=new.application_id
      and charge_type='processing_fee' and source='system' and status='paid';
  update public.nyilora_accounting_entries e set loan_id=new.id
    from public.nyilora_charges c
    where c.business_id=new.business_id and c.application_id=new.application_id
      and e.business_id=new.business_id and e.source_table='nyilora_charges'
      and e.source_id=c.id::text and e.loan_id is null;
  return new;
end $$;
drop trigger if exists nyilora_link_prepaid_fees_to_loan_trg on public.loans;
create trigger nyilora_link_prepaid_fees_to_loan_trg after insert on public.loans
  for each row execute function public.nyilora_link_prepaid_fees_to_loan();
revoke all on function public.nyilora_link_prepaid_fees_to_loan() from public,anon,authenticated;

notify pgrst,'reload schema';
commit;

select 'fee_prepare_function' as check_name,
  to_regprocedure('public.nyilora_prepare_disbursement_fees(uuid)') is not null as ready
union all select 'disbursement_fee_guard',exists(select 1 from pg_trigger
  where tgname='nyilora_require_paid_fees_before_loan_trg' and not tgisinternal)
union all select 'prepaid_fee_link',exists(select 1 from pg_trigger
  where tgname='nyilora_link_prepaid_fees_to_loan_trg' and not tgisinternal);
