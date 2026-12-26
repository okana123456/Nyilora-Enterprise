-- READ ONLY. Checks whether Jacinter's 24 Dec rollover followed Nyilora's saved grace settings.
select l.loan_no,l.disbursement_date,l.first_repayment_date,
  (select max(s.due_date) from public.loan_schedules s
    where s.loan_id=l.id and s.installment_no between 1 and 4) as original_fourth_due,
  l.maturity_date as current_rolled_maturity,
  l.term_weeks,a.applied_term_weeks,
  p.name as product_name,p.grace_period_days as product_grace_days,
  st.default_grace_period as company_grace_days,
  st.default_late_penalty_pct as company_penalty_pct,
  pen.date_charged as penalty_date,pen.penalty_amount,
  (select count(*) from public.loan_repayments r
    where r.loan_id=l.id and r.penalty_portion>0) as penalty_payment_rows
from public.loans l
join public.loan_clients c on c.id=l.client_id and c.business_id=l.business_id
left join public.loan_applications a on a.id=l.application_id
left join public.loan_products p on p.id=l.product_id
left join public.loan_settings st on st.business_id=l.business_id
left join public.loan_penalties pen on pen.loan_id=l.id
where l.business_id='BIZ-A1C8E7FBD382' and l.loan_no='630605'
  and c.full_name ilike '%jacinter%';
