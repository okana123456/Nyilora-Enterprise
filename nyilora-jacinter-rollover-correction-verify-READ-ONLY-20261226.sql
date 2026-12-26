-- READ ONLY. Final reconciliation of Jacinter's 4-week loan and reversed penalty.
select l.loan_no,l.status,l.term_weeks,l.maturity_date,l.total_payable,l.total_paid,
  l.outstanding_balance,
  (select count(*) from public.loan_schedules s where s.loan_id=l.id and s.business_id=l.business_id) as installments,
  (select coalesce(sum(s.total_paid),0) from public.loan_schedules s
    where s.loan_id=l.id and s.business_id=l.business_id) as schedule_paid,
  (select coalesce(sum(r.loan_portion),0) from public.loan_repayments r
    where r.loan_id=l.id and r.business_id=l.business_id) as repayment_loan_total,
  (select bool_and(p.is_waived) from public.loan_penalties p
    where p.loan_id=l.id and p.business_id=l.business_id
      and p.reason ilike '%rollover%') as penalty_waived,
  (select c.status from public.nyilora_charges c
    where c.loan_id=l.id and c.business_id=l.business_id and c.charge_type='penalty'
    order by c.created_at desc limit 1) as charge_status,
  (select coalesce(sum(e.debit-e.credit),0) from public.nyilora_accounting_entries e
    where e.business_id=l.business_id and e.loan_id=l.id
      and e.source_table='nyilora_charges'
      and e.source_id='949f4a69-000c-49cd-bd1a-e5208bf48e69'
      and e.account_code='1150') as penalty_receivable_net,
  (select coalesce(sum(e.credit-e.debit),0) from public.nyilora_accounting_entries e
    where e.business_id=l.business_id and e.loan_id=l.id
      and e.source_table='nyilora_charges'
      and e.source_id='949f4a69-000c-49cd-bd1a-e5208bf48e69'
      and e.account_code='4010') as penalty_income_net
from public.loans l
where l.business_id='BIZ-A1C8E7FBD382' and l.loan_no='630605';
