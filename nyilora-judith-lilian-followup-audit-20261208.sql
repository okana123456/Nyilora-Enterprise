-- READ ONLY. Nyilora Supabase SQL Editor. Narrow follow-up for two accounts.
-- M-Pesa references are masked; ID numbers, phones and message text omitted.
with judith as (
  select id,business_id from public.loan_clients
  where business_id='BIZ-A1C8E7FBD382'
    and lower(full_name) like '%judith%akinyi%ochieng%'
), lilian as (
  select id,business_id,id_number from public.loan_clients
  where business_id='BIZ-A1C8E7FBD382'
    and lower(full_name) like '%lilian%atieno%onyango%'
), judith_repayment as (
  select r.id,r.loan_id,r.business_id from public.loan_repayments r
  join public.loans l on l.id=r.loan_id and l.business_id=r.business_id
  join judith j on j.id=l.client_id and j.business_id=l.business_id
  where r.amount=400 and r.loan_portion=400
), judith_receipt as (
  select cr.id,cr.business_id,cr.amount,cr.payment_reference from public.nyilora_charge_receipts cr
  join public.nyilora_charges c on c.id=cr.charge_id and c.business_id=cr.business_id
  join judith j on j.id=c.client_id and j.business_id=c.business_id
)
select 'JUDITH SCHEDULE' as section,s.id::text as reference,
  jsonb_build_object('loan_id',s.loan_id,'installment',s.installment_no,
    'due_date',s.due_date,'due',s.total_due,'paid',s.total_paid,'status',s.status) as details
from public.loan_schedules s join judith_repayment r on r.loan_id=s.loan_id
union all
select 'JUDITH JOURNAL',e.id::text,
  jsonb_build_object('source',e.source_table,'source_id',e.source_id,'entry_key',e.entry_key,
    'account_code',e.account_code,'debit',e.debit,'credit',e.credit,'entry_date',e.entry_date)
from public.nyilora_accounting_entries e
where e.business_id='BIZ-A1C8E7FBD382'
  and (e.source_id in (select r.id::text from judith_repayment r)
    or e.source_id in (select cr.id::text from judith_receipt cr))
union all
select 'JUDITH CHARGE RECEIPT',right(cr.payment_reference,4),
  jsonb_build_object('receipt_id',cr.id,'amount',cr.amount,
    'reference_length',length(cr.payment_reference),
    'matches_saved_paybill_callback',exists(select 1 from public.mpesa_callback_queue q
      where q.business_id=cr.business_id and upper(q.trans_id)=upper(cr.payment_reference)))
from judith_receipt cr
union all
select 'LILIAN APPLICATION',a.application_no,
  jsonb_build_object('application_id',a.id,'status',a.status,'loan_type',a.loan_type,
    'applied_amount',a.applied_amount,'created_at',a.created_at)
from public.loan_applications a join lilian l on l.id=a.client_id and l.business_id=a.business_id
union all
select 'PENDING MPESA KES 500',right(q.trans_id,4),
  jsonb_build_object('queue_id',q.id,'received_at',q.created_at,
    'account_matches_lilian',exists(select 1 from lilian l where l.business_id=q.business_id
      and regexp_replace(coalesce(q.bill_ref_number,''),'[^0-9]','','g')=
          regexp_replace(coalesce(l.id_number,''),'[^0-9]','','g')),
    'confirmed',q.confirmed,'dismissed',q.dismissed,'review_reason',q.review_reason)
from public.mpesa_callback_queue q
where q.business_id='BIZ-A1C8E7FBD382' and q.trans_amount=500
  and q.created_at>=date '2026-12-01' and not q.confirmed and not q.dismissed
union all
select 'PENDING MANUAL KES 500',right(u.mpesa_reference,4),
  jsonb_build_object('unmatched_id',u.id,'received_at',u.created_at,
    'account_matches_lilian',exists(select 1 from lilian l where l.business_id=u.business_id
      and regexp_replace(coalesce(u.account_number,''),'[^0-9]','','g')=
          regexp_replace(coalesce(l.id_number,''),'[^0-9]','','g')),
    'resolved',u.resolved)
from public.unmatched_payments u
where u.business_id='BIZ-A1C8E7FBD382' and u.amount=500
  and u.created_at>=date '2026-12-01' and not u.resolved
order by section,reference;
