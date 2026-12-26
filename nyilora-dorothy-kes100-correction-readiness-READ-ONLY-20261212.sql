-- READ ONLY. Exact KES 100 reallocation readiness for Akinyi Dorothy and
-- Dorothy Akoth Omolo in Nyilora Enterprise. No ID numbers or phones.
with target as (
  select r.*,l.loan_no,l.client_id,l.total_payable,l.total_interest,
    l.total_paid as saved_loan_paid,l.outstanding_balance as saved_balance
  from public.loan_repayments r
  join public.loans l on l.id=r.loan_id and l.business_id=r.business_id
  where r.business_id='BIZ-A1C8E7FBD382'
    and r.id='87f4f6a4-c894-4ccd-8736-fbb54fd8e8f6'::uuid
), loans_of_interest as (
  select l.* from public.loans l
  where l.business_id='BIZ-A1C8E7FBD382'
    and l.id in ('945c3fed-bcbe-4a8c-960f-d543538d884d'::uuid,
                 '7383b900-17e9-413c-8e0b-7a874b08c7b6'::uuid)
), findings as (
  select 'TARGET REPAYMENT'::text as section,t.loan_no as loan_no,t.id::text as record_id,
    jsonb_build_object('amount',t.amount,'loan_portion',t.loan_portion,
      'principal',t.principal_portion,'interest',t.interest_portion,
      'penalty',t.penalty_portion,'registration',t.registration_fee_portion,
      'processing',t.processing_fee_portion,'credit',t.credit_portion,
      'receipt_last_four',right(coalesce(t.payment_reference,t.receipt_no),4),
      'payment_method',t.payment_method,'payment_date',t.payment_date,
      'recorded_at',t.created_at,'sms_balance_after',t.sms_balance_after,
      'branch_id',t.branch_id,'collected_by',t.collected_by) as details
  from target t
  union all
  select 'LOAN',l.loan_no,l.id::text,
    jsonb_build_object('client_id',l.client_id,'branch_id',l.branch_id,
      'status',l.status,'total_payable',l.total_payable,'interest',l.total_interest,
      'paid',l.total_paid,'balance',l.outstanding_balance,
      'arrears',l.arrears_amount,'overdue_days',l.overdue_days,
      'repayment_loan_sum',(select coalesce(sum(r.loan_portion),0)
        from public.loan_repayments r where r.business_id=l.business_id and r.loan_id=l.id),
      'schedule_paid_sum',(select coalesce(sum(s.total_paid),0)
        from public.loan_schedules s where s.business_id=l.business_id and s.loan_id=l.id))
  from loans_of_interest l
  union all
  select 'SCHEDULE',l.loan_no,s.id::text,
    jsonb_build_object('installment',s.installment_no,'due_date',s.due_date,
      'due',s.total_due,'paid',s.total_paid,'status',s.status,
      'principal_paid',s.principal_paid,'interest_paid',s.interest_paid)
  from public.loan_schedules s
  join loans_of_interest l on l.id=s.loan_id
  union all
  select 'RECENT REPAYMENT',l.loan_no,r.id::text,
    jsonb_build_object('amount',r.amount,'loan_portion',r.loan_portion,
      'principal',r.principal_portion,'interest',r.interest_portion,
      'recorded_at_kenya',to_char(r.created_at at time zone 'Africa/Nairobi','YYYY-MM-DD HH24:MI'),
      'receipt_last_four',right(coalesce(r.payment_reference,r.receipt_no),4))
  from public.loan_repayments r
  join loans_of_interest l on l.id=r.loan_id
  where r.business_id=l.business_id and r.created_at>=timestamptz '2026-12-11 00:00:00+03'
  union all
  select 'ACCOUNTING',t.loan_no,e.id::text,
    jsonb_build_object('source_table',e.source_table,'entry_key',e.entry_key,
      'account',e.account_code,'debit',e.debit,'credit',e.credit,
      'loan_id',e.loan_id,'branch_id',e.branch_id,'entry_date',e.entry_date)
  from public.nyilora_accounting_entries e
  join target t on e.business_id=t.business_id and e.source_table='loan_repayments'
    and e.source_id=t.id::text
  union all
  select 'CALLBACK',t.loan_no,q.id::text,
    jsonb_build_object('amount',q.trans_amount,'confirmed',q.confirmed,
      'loan_id',q.loan_id,'repayment_id',q.repayment_id,
      'receipt_last_four',right(q.trans_id,4))
  from public.mpesa_callback_queue q
  join target t on q.business_id=t.business_id
    and upper(q.trans_id)=upper(t.payment_reference)
  union all
  select 'UNMATCHED COPY',t.loan_no,u.id::text,
    jsonb_build_object('amount',u.amount,'resolved',u.resolved,
      'loan_id',u.loan_id,'repayment_id',u.repayment_id,
      'receipt_last_four',right(u.mpesa_reference,4))
  from public.unmatched_payments u
  join target t on u.business_id=t.business_id
    and upper(u.mpesa_reference)=upper(t.payment_reference)
  union all
  select 'SMS',t.loan_no,o.id::text,
    jsonb_build_object('status',o.status,'client_id',o.client_id,
      'loan_id',o.loan_id,'queued_at',o.queued_at,'sent_at',o.sent_at,
      'has_balance_text',o.message ~* 'balance')
  from public.nyilora_sms_outbox o
  join target t on o.business_id=t.business_id and o.repayment_id=t.id
  union all
  select 'LEGACY JOURNAL',t.loan_no,j.id::text,
    jsonb_build_object('date',j.date,'amount',j.amount,'debit',j.debit,
      'credit',j.credit,'ref_matches_receipt',j.ref=t.receipt_no)
  from public.journal_entries j
  join target t on j.business_id=t.business_id and j.ref=t.receipt_no
)
select section,loan_no,record_id,details from findings
order by section,loan_no,record_id;
