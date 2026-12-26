-- Run ONCE in NYILORA's Supabase SQL Editor after reviewing the audit.
-- Lucia's KES 5,000 loan is an approved ONE-LOAN exception to Super Wima's
-- KES 4,000 maximum. Keep the product's limit unchanged for other borrowers.
-- Daily collections may begin 18 Dec; the first weekly due date remains 24 Dec.
-- Expected: 4 weeks x 6.25% flat weekly = KES 1,250 interest;
-- total payable KES 6,250, four weekly installments of KES 1,562.50.
begin;

do $$
declare
  v_client public.loan_clients%rowtype;
  v_loan public.loans%rowtype;
  v_app public.loan_applications%rowtype;
  v_product public.loan_products%rowtype;
  v_schedule_count integer;
  v_due numeric;
  v_paid numeric;
begin
  select * into strict v_client from public.loan_clients
  where business_id='BIZ-A1C8E7FBD382'
    and regexp_replace(coalesce(id_number,''),'[^0-9]','','g')='6781107'
  for update;

  select * into strict v_loan from public.loans
  where id='67ce2d91-ab81-4a86-9e78-0f8208a3485d'::uuid
    and business_id=v_client.business_id and client_id=v_client.id
    and loan_no='849929' for update;

  select * into strict v_app from public.loan_applications
  where id=v_loan.application_id and business_id=v_loan.business_id
    and client_id=v_loan.client_id and branch_id=v_loan.branch_id
    and application_no='440469' for update;

  select * into strict v_product from public.loan_products
  where id='04a724a1-3bf7-43bb-91ae-8c32119aa59b'::uuid
    and business_id=v_loan.business_id for update;

  if lower(regexp_replace(trim(v_product.name),'\s+',' ','g'))<>'super wima'
    or v_product.is_active is distinct from true
    or v_product.min_amount<>3000 or v_product.max_amount<>4000
    or v_product.interest_rate<>6.25 or v_product.interest_type<>'flat'
    or v_product.interest_period<>'weekly' then
    raise exception 'Super Wima product terms changed; no correction made';
  end if;

  if v_loan.status<>'active' or v_loan.product_id is distinct from
      '765150c6-58fc-49d3-87ef-a027e7d72660'::uuid
    or v_loan.principal_amount<>5000 or v_loan.disbursed_amount<>5000
    or v_loan.disbursement_date<>date '2026-12-17'
    or v_loan.first_repayment_date<>date '2026-12-24'
    or v_loan.maturity_date<>date '2027-01-14'
    or v_loan.term_weeks<>4 or v_loan.interest_rate<>5
    or v_loan.interest_type<>'flat' or v_loan.total_interest<>1000
    or v_loan.total_payable<>6000 or v_loan.weekly_installment<>1500
    or v_loan.total_paid<>0 or v_loan.outstanding_balance<>6000
    or v_loan.arrears_amount<>0 or v_loan.overdue_days<>0
    or v_app.status<>'disbursed'
    or v_app.product_id is distinct from v_loan.product_id
    or v_app.applied_amount<>5000 or v_app.applied_term_weeks<>4 then
    raise exception 'Lucia loan or application changed since audit; no correction made';
  end if;

  perform 1 from public.loan_schedules where loan_id=v_loan.id for update;
  select count(*),coalesce(sum(total_due),0),coalesce(sum(total_paid),0)
    into v_schedule_count,v_due,v_paid
  from public.loan_schedules where loan_id=v_loan.id;
  if v_schedule_count<>4 or v_due<>6000 or v_paid<>0
    or exists(select 1 from public.loan_schedules s where s.loan_id=v_loan.id
      and (s.installment_no not between 1 and 4
        or s.due_date<>date '2026-12-24'+(s.installment_no-1)*7
        or s.principal_due<>1250 or s.interest_due<>250 or s.total_due<>1500
        or s.principal_paid<>0 or s.interest_paid<>0
        or s.penalty_charged<>0 or s.status<>'pending'))
    or exists(select 1 from public.loan_repayments where loan_id=v_loan.id)
    or exists(select 1 from public.loan_penalties where loan_id=v_loan.id) then
    raise exception 'Payments, penalties or schedule changes exist; no correction made';
  end if;

  update public.loan_schedules set interest_due=312.50,total_due=1562.50,
    updated_at=now() where loan_id=v_loan.id and business_id=v_loan.business_id;
  update public.loans set product_id=v_product.id,interest_rate=6.25,
    total_interest=1250,total_payable=6250,weekly_installment=1562.50,
    outstanding_balance=6250,updated_at=now()
  where id=v_loan.id and business_id=v_loan.business_id;
  update public.loan_applications set product_id=v_product.id,updated_at=now()
  where id=v_app.id and business_id=v_app.business_id;

  insert into public.nyilora_domain_audit
    (business_id,branch_id,action,entity_type,entity_id,old_value,new_value)
  values(v_loan.business_id,v_loan.branch_id,
    'loan_product_exception_super_wima','loans',v_loan.id::text,
    jsonb_build_object('product_id',v_loan.product_id,'interest_rate',5,
      'total_interest',1000,'total_payable',6000,'outstanding_balance',6000,
      'application_id',v_app.id),
    jsonb_build_object('product_id',v_product.id,'interest_rate',6.25,
      'total_interest',1250,'total_payable',6250,'outstanding_balance',6250,
      'application_id',v_app.id,'approved_exception','KES 5000 principal exceeds Super Wima maximum of KES 4000 for this loan only',
      'daily_collections_begin','2026-12-18','first_weekly_due','2026-12-24'));
end $$;

commit;

select l.business_id,l.loan_no,p.name as loan_product,ap.name as application_product,
  l.principal_amount,l.interest_rate,l.term_weeks,l.total_interest,
  l.total_payable,l.total_paid,l.outstanding_balance,
  l.first_repayment_date,l.maturity_date,count(s.id) as installments,
  sum(s.total_due) as schedule_total,sum(s.total_paid) as schedule_paid,
  min(s.due_date) as first_weekly_due,max(s.due_date) as last_weekly_due
from public.loans l
join public.loan_products p on p.id=l.product_id
join public.loan_applications a on a.id=l.application_id
join public.loan_products ap on ap.id=a.product_id
left join public.loan_schedules s on s.loan_id=l.id
where l.id='67ce2d91-ab81-4a86-9e78-0f8208a3485d'::uuid
  and l.business_id='BIZ-A1C8E7FBD382'
group by l.business_id,l.loan_no,p.name,ap.name,l.principal_amount,
  l.interest_rate,l.term_weeks,l.total_interest,l.total_payable,
  l.total_paid,l.outstanding_balance,l.first_repayment_date,l.maturity_date;
