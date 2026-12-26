-- Run in Nyilora's Supabase SQL Editor. READ ONLY.
-- Matches the ID number supplied for Lucia without displaying it in the result.
-- Return the result before changing the product or repayment schedule.
with lucia as (
  select c.id, c.business_id, c.full_name
  from public.loan_clients c
  where regexp_replace(coalesce(c.id_number,''),'[^0-9]','','g') = '6781107'
), target_products as (
  select p.business_id,
    jsonb_agg(jsonb_build_object(
      'id',p.id,'name',p.name,'min_amount',p.min_amount,
      'max_amount',p.max_amount,'interest_rate',p.interest_rate,
      'interest_type',p.interest_type,'interest_period',p.interest_period,
      'min_term_weeks',p.min_term_weeks,'max_term_weeks',p.max_term_weeks,
      'is_active',p.is_active
    ) order by p.name) as products
  from public.loan_products p
  where lower(regexp_replace(trim(p.name),'\s+',' ','g')) in ('wima','super wima')
  group by p.business_id
)
select c.business_id,c.full_name,l.loan_no,l.id as loan_id,l.status,
  l.principal_amount,l.disbursed_amount,l.disbursement_date,
  l.first_repayment_date,l.maturity_date,l.term_weeks,
  l.product_id,lp.name as saved_product,l.interest_rate,l.interest_type,
  l.total_interest,l.total_payable,l.weekly_installment,l.total_paid,
  l.outstanding_balance,l.arrears_amount,l.overdue_days,
  a.application_no,a.status as application_status,a.product_id as application_product_id,
  ap.name as application_product,a.applied_amount,a.applied_term_weeks,
  coalesce(r.payment_count,0) as payment_count,
  coalesce(r.cash_received,0) as cash_received,
  coalesce(r.paid_toward_loan,0) as paid_toward_loan,
  coalesce(s.installments,0) as installments,
  coalesce(s.scheduled_due,0) as scheduled_due,
  coalesce(s.scheduled_paid,0) as scheduled_paid,
  s.schedule_rows,
  coalesce(pen.penalty_count,0) as penalty_count,
  tp.products as available_wima_products
from lucia c
left join public.loans l on l.client_id=c.id and l.business_id=c.business_id
left join public.loan_products lp on lp.id=l.product_id
left join public.loan_applications a on a.id=l.application_id
left join public.loan_products ap on ap.id=a.product_id
left join lateral (
  select count(*) as payment_count,
    coalesce(sum(x.amount),0) as cash_received,
    coalesce(sum(coalesce(x.loan_portion,x.amount)),0) as paid_toward_loan
  from public.loan_repayments x where x.loan_id=l.id
) r on true
left join lateral (
  select count(*) as installments,
    coalesce(sum(x.total_due),0) as scheduled_due,
    coalesce(sum(x.total_paid),0) as scheduled_paid,
    jsonb_agg(jsonb_build_object('no',x.installment_no,'due_date',x.due_date,
      'due',x.total_due,'paid',x.total_paid,'status',x.status)
      order by x.installment_no) as schedule_rows
  from public.loan_schedules x where x.loan_id=l.id
) s on true
left join lateral (
  select count(*) as penalty_count
  from public.loan_penalties x where x.loan_id=l.id
) pen on true
left join target_products tp on tp.business_id=c.business_id
order by c.business_id,l.created_at desc nulls last;
