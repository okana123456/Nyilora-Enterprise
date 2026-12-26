-- READ ONLY. Run in Nyilora's Supabase SQL Editor.
-- Checks all Jacinter clients without displaying ID numbers, phones, or messages.
with clients as (
  select c.id,c.business_id,c.full_name
  from public.loan_clients c
  where c.business_id='BIZ-A1C8E7FBD382'
    and (c.full_name ilike '%jacinter%' or c.full_name ilike '%jacinth%')
), target_loans as (
  select l.*,c.full_name from public.loans l join clients c
    on c.id=l.client_id and c.business_id=l.business_id
)
select c.full_name,l.loan_no,l.id as loan_id,l.status,
  l.disbursement_date,l.first_repayment_date,l.maturity_date,l.term_weeks,
  lp.name as loan_product,l.principal_amount,l.total_interest,l.total_payable,
  l.total_paid,l.outstanding_balance,l.arrears_amount,l.overdue_days,
  l.rollover_applied,l.penalty_applied,
  a.application_no,a.status as application_status,
  a.applied_term_weeks,a.applied_amount,ap.name as application_product,
  (select count(*) from public.loan_repayments r where r.loan_id=l.id) as payment_count,
  (select coalesce(sum(r.amount),0) from public.loan_repayments r where r.loan_id=l.id) as cash_received_kes,
  (select coalesce(sum(r.loan_portion),0) from public.loan_repayments r where r.loan_id=l.id) as paid_to_loan_kes,
  (select coalesce(sum(r.penalty_portion),0) from public.loan_repayments r where r.loan_id=l.id) as paid_to_penalty_kes,
  (select jsonb_agg(jsonb_build_object('no',s.installment_no,'due_date',s.due_date,
      'due',s.total_due,'paid',s.total_paid,'status',s.status)
      order by s.installment_no)
    from public.loan_schedules s where s.loan_id=l.id) as schedules,
  (select jsonb_agg(jsonb_build_object('id',p.id,'date',p.date_charged,
      'amount',p.penalty_amount,'reason',p.reason,'waived',p.is_waived)
      order by p.date_charged,p.id)
    from public.loan_penalties p where p.loan_id=l.id) as penalties,
  (select jsonb_agg(jsonb_build_object('id',ch.id,'type',ch.charge_type,
      'amount',ch.amount,'paid',ch.amount_paid,'status',ch.status,
      'date',ch.charge_date,'source',ch.source)
      order by ch.charge_date,ch.id)
    from public.nyilora_charges ch where ch.business_id=l.business_id and ch.loan_id=l.id
      and ch.charge_type='penalty') as penalty_charges,
  (select jsonb_agg(jsonb_build_object('date',r.payment_date at time zone 'Africa/Nairobi',
      'amount',r.amount,'to_loan',r.loan_portion,'to_penalty',r.penalty_portion)
      order by r.payment_date,r.id)
    from public.loan_repayments r where r.loan_id=l.id) as payments,
  (select jsonb_agg(jsonb_build_object('at',d.created_at,'action',d.action,
      'new_value',d.new_value) order by d.created_at)
    from public.nyilora_domain_audit d
    where d.entity_type='loans' and d.entity_id=l.id::text
      and d.action='one_time_rollover') as rollover_audit
from clients c
left join target_loans l on l.client_id=c.id
left join public.loan_products lp on lp.id=l.product_id
left join public.loan_applications a on a.id=l.application_id
left join public.loan_products ap on ap.id=a.product_id
order by c.full_name,l.disbursement_date desc nulls last;
