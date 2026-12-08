-- READ ONLY. Run in Nyilora's Supabase SQL Editor before any correction.
-- This verifies the exact rows and accounting entries that a guarded correction would touch.
-- No phone, national ID, message text, or complete M-Pesa receipt is returned.
with target as (
  select c.id as client_id,c.business_id from public.loan_clients c
  where c.business_id='BIZ-A1C8E7FBD382'
    and lower(c.full_name) like '%judith%akinyi%ochieng%'
), loan as (
  select l.* from public.loans l join target t
    on t.client_id=l.client_id and t.business_id=l.business_id
  where l.id='bb7bd2c1-652c-4d39-987f-f6f5dbd5d743'
), rows_to_check as (
  select 'MISCLASSIFIED REPAYMENT' as section,r.id::text as reference,
    jsonb_build_object('amount',r.amount,'loan_portion',r.loan_portion,
      'principal',r.principal_portion,'interest',r.interest_portion,
      'registration',r.registration_fee_portion,'processing',r.processing_fee_portion,
      'sms_balance_after',r.sms_balance_after,
      'callback_matches',exists(select 1 from public.mpesa_callback_queue q
         where q.business_id=r.business_id and upper(q.trans_id)=upper(r.payment_reference))) as details
  from public.loan_repayments r join loan l on l.id=r.loan_id and l.business_id=r.business_id
  where r.id='8df75ba5-021d-40e2-b6e4-2e49a8d50c3e'
  union all
  select 'FIRST INSTALLMENT',s.id::text,
    jsonb_build_object('principal_due',s.principal_due,'interest_due',s.interest_due,
      'principal_paid',s.principal_paid,'interest_paid',s.interest_paid,
      'total_paid',s.total_paid,'status',s.status)
  from public.loan_schedules s join loan l on l.id=s.loan_id and l.business_id=s.business_id
  where s.installment_no=1
  union all
  select 'FEE CHARGE',c.id::text,
    jsonb_build_object('type',c.charge_type,'source',c.source,'amount',c.amount,
      'paid',c.amount_paid,'status',c.status,'loan_matches',c.loan_id=l.id)
  from public.nyilora_charges c join loan l on l.client_id=c.client_id and l.business_id=c.business_id
  where c.id in ('1fb3429d-ea00-4057-94dd-d300329af223',
                 'cd078cc6-d4aa-4db0-856d-2493aec8675a',
                 '918784e0-d65a-48ca-8d86-10d4752d54e5')
  union all
  select 'MANUAL RECEIPT',cr.id::text,
    jsonb_build_object('amount',cr.amount,'method',cr.payment_method,
      'charge_id',cr.charge_id,'reference_length',length(cr.payment_reference),
      'callback_matches',exists(select 1 from public.mpesa_callback_queue q
         where q.business_id=cr.business_id and upper(q.trans_id)=upper(cr.payment_reference)))
  from public.nyilora_charge_receipts cr join target t on t.business_id=cr.business_id
  where cr.id='ea68cc35-76d2-4113-980a-ad7dcc0bba4f'
  union all
  select 'LOAN TOTAL',l.id::text,
    jsonb_build_object('total_payable',l.total_payable,'saved_paid',l.total_paid,
      'saved_balance',l.outstanding_balance,
      'repayment_loan_sum',(select sum(r.loan_portion) from public.loan_repayments r where r.loan_id=l.id),
      'schedule_paid_sum',(select sum(s.total_paid) from public.loan_schedules s where s.loan_id=l.id))
  from loan l
  union all
  select 'CORRECTION JOURNAL PRESENT',l.id::text,
    jsonb_build_object('count',(select count(*) from public.nyilora_accounting_entries e
      where e.business_id=l.business_id and e.source_table='judith_fee_reconciliation_20261208'))
  from loan l
  union all
  select 'EXISTING CHARGE JOURNAL',e.id::text,
    jsonb_build_object('source',e.source_table,'source_id',e.source_id,
      'entry_key',e.entry_key,'account',e.account_code,'debit',e.debit,'credit',e.credit)
  from public.nyilora_accounting_entries e
  where e.business_id='BIZ-A1C8E7FBD382'
    and ((e.source_table='nyilora_charges'
            and e.source_id='918784e0-d65a-48ca-8d86-10d4752d54e5')
      or (e.source_table='nyilora_charge_receipts'
            and e.source_id='ea68cc35-76d2-4113-980a-ad7dcc0bba4f'))
)
select section,reference,details from rows_to_check order by section,reference;
