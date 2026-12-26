-- Nyilora only. Read-only second audit for loan 329770 and the two cash entries.
-- No client identity, phone, or message content is returned.
WITH loan AS (
  SELECT id,business_id FROM public.loans
  WHERE business_id='BIZ-A1C8E7FBD382' AND loan_no='329770'
), cash AS (
  SELECT r.id FROM public.loan_repayments r JOIN loan l ON l.id=r.loan_id
  WHERE r.id IN ('10d9e7c1-de28-463e-80a5-3b724bde0d14',
                 '46d3068b-07a7-4800-882e-5967b141fcbd')
), charge AS (
  SELECT c.id FROM public.nyilora_charges c JOIN loan l ON l.id=c.loan_id
  WHERE c.charge_type='penalty' AND c.amount=137.50
)
SELECT 'SCHEDULE' AS section,s.id AS record_id,
  jsonb_build_object('installment',s.installment_no,'due_date',s.due_date,
    'due',s.total_due,'paid',s.total_paid,'status',s.status,
    'principal_due',s.principal_due,'principal_paid',s.principal_paid,
    'interest_due',s.interest_due,'interest_paid',s.interest_paid) AS details
FROM public.loan_schedules s JOIN loan l ON l.id=s.loan_id
UNION ALL
SELECT 'ACCOUNTING',e.id,
  jsonb_build_object('source',e.source_table,'source_id',e.source_id,
    'entry_key',e.entry_key,'account',e.account_code,
    'debit',e.debit,'credit',e.credit,'date',e.entry_date)
FROM public.nyilora_accounting_entries e JOIN loan l ON l.id=e.loan_id
WHERE (e.source_table='loan_repayments' AND e.source_id IN (SELECT id::text FROM cash))
   OR (e.source_table='nyilora_charges' AND e.source_id IN (SELECT id::text FROM charge))
   OR (e.source_table='loan_penalties')
UNION ALL
SELECT 'EXCESS',e.id,
  jsonb_build_object('original',e.amount_original,'available',e.amount_available,
    'status',e.status,'repayment_id',e.repayment_id)
FROM public.nyilora_excess_ledger e JOIN loan l ON l.id=e.loan_id
WHERE e.repayment_id IN (SELECT id FROM cash)
UNION ALL
SELECT 'SMS',m.id,
  jsonb_build_object('repayment_id',m.repayment_id,'status',m.status,
    'sent_at',m.sent_at)
FROM public.nyilora_sms_outbox m JOIN loan l ON l.id=m.loan_id
WHERE m.repayment_id IN (SELECT id FROM cash)
ORDER BY section,record_id;
