-- Nyilora only. Read-only audit; no balances or payments are changed.
-- Does not return client phone, ID number, or full M-Pesa references.
WITH client AS (
  SELECT id, full_name FROM public.loan_clients
  WHERE business_id='BIZ-A1C8E7FBD382'
    AND full_name ILIKE '%Milka%' AND full_name ILIKE '%Auma%'
), loan AS (
  SELECT l.*, c.full_name FROM public.loans l
  JOIN client c ON c.id=l.client_id
  WHERE l.business_id='BIZ-A1C8E7FBD382'
), repayment AS (
  SELECT r.*, l.loan_no FROM public.loan_repayments r
  JOIN loan l ON l.id=r.loan_id
  WHERE r.business_id='BIZ-A1C8E7FBD382'
)
SELECT 'CLIENT' AS section, c.full_name AS client_name, NULL::text AS loan_no,
  c.id AS record_id,
  jsonb_build_object('matching_clients',(SELECT count(*) FROM client),
    'loan_count',(SELECT count(*) FROM loan)) AS details
FROM client c
UNION ALL
SELECT 'LOAN', l.full_name, l.loan_no, l.id,
  jsonb_build_object('status',l.status,'principal',l.principal_amount,
    'total_payable',l.total_payable,'total_paid',l.total_paid,
    'balance',l.outstanding_balance,'arrears',l.arrears_amount,
    'overdue_days',l.overdue_days,
    'repayment_loan_total',(SELECT coalesce(sum(r.loan_portion),0) FROM repayment r WHERE r.loan_id=l.id),
    'schedule_paid',(SELECT coalesce(sum(s.total_paid),0) FROM public.loan_schedules s WHERE s.loan_id=l.id),
    'schedule_due',(SELECT coalesce(sum(s.total_due),0) FROM public.loan_schedules s WHERE s.loan_id=l.id),
    'payment_count',(SELECT count(*) FROM repayment r WHERE r.loan_id=l.id))
FROM loan l
UNION ALL
SELECT 'REPAYMENT', l.full_name, r.loan_no, r.id,
  jsonb_build_object('amount',r.amount,'to_loan',r.loan_portion,
    'principal',r.principal_portion,'interest',r.interest_portion,
    'penalty',r.penalty_portion,'method',r.payment_method,
    'reference_last_four',right(coalesce(r.payment_reference,''),4),
    'payment_at',r.payment_date,'created_at',r.created_at,
    'notes',r.notes,
    'accounting_rows',(SELECT count(*) FROM public.nyilora_accounting_entries e
      WHERE e.business_id=r.business_id AND e.source_table='loan_repayments' AND e.source_id=r.id::text),
    'callback_rows',(SELECT count(*) FROM public.mpesa_callback_queue q
      WHERE q.business_id=r.business_id AND q.repayment_id=r.id),
    'sms_rows',(SELECT count(*) FROM public.nyilora_sms_outbox m
      WHERE m.business_id=r.business_id AND m.repayment_id=r.id))
FROM repayment r JOIN loan l ON l.id=r.loan_id
UNION ALL
SELECT 'PENALTY', l.full_name, l.loan_no, p.id,
  jsonb_build_object('amount',p.penalty_amount,'date',p.date_charged,
    'reason',p.reason,'waived',p.is_waived)
FROM public.loan_penalties p JOIN loan l ON l.id=p.loan_id
UNION ALL
SELECT 'CHARGE', c.full_name, l.loan_no, ch.id,
  jsonb_build_object('type',ch.charge_type,'amount',ch.amount,
    'paid',ch.amount_paid,'status',ch.status,'source',ch.source,
    'description',ch.description)
FROM public.nyilora_charges ch JOIN client c ON c.id=ch.client_id
LEFT JOIN loan l ON l.id=ch.loan_id
ORDER BY client_name, loan_no, section, record_id;
