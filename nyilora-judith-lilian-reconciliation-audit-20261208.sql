-- READ ONLY. Run in Nyilora's Supabase SQL Editor.
-- Matches only the two named clients; does not expose national IDs, phones,
-- full M-Pesa receipts, or SMS text. No balances or messages are changed.
with targets as (
  select c.id,c.business_id,c.branch_id,c.full_name,c.id_number,c.registration_fee
  from public.loan_clients c
  where c.business_id='BIZ-A1C8E7FBD382'
    and (lower(c.full_name) like '%judith%akinyi%ochieng%'
      or lower(c.full_name) like '%lilian%atieno%onyango%')
), target_loans as (
  select l.* from public.loans l join targets t
    on t.id=l.client_id and t.business_id=l.business_id
), target_repayments as (
  select r.*,l.client_id,l.loan_no from public.loan_repayments r
  join target_loans l on l.id=r.loan_id and l.business_id=r.business_id
), target_charges as (
  select c.* from public.nyilora_charges c join targets t
    on t.id=c.client_id and t.business_id=c.business_id
), target_queue as (
  select q.*,t.id as client_id from public.mpesa_callback_queue q
  join targets t on t.business_id=q.business_id
  where q.created_at>=date '2026-11-01'
    and (regexp_replace(coalesce(q.bill_ref_number,''),'[^0-9]','','g')=
         regexp_replace(coalesce(t.id_number,''),'[^0-9]','','g')
      or q.loan_id in (select l.id from target_loans l where l.client_id=t.id)
      or q.repayment_id in (select r.id from target_repayments r where r.client_id=t.id))
)
select 'CLIENT' as section,t.full_name as client,t.id::text as reference,
  jsonb_build_object('business_id',t.business_id,'registration_fee_saved',t.registration_fee,
    'loan_count',(select count(*) from target_loans l where l.client_id=t.id)) as details
from targets t
union all
select 'LOAN',t.full_name,l.loan_no,
  jsonb_build_object('loan_id',l.id,'status',l.status,'principal',l.principal_amount,
    'total_payable',l.total_payable,'saved_total_paid',l.total_paid,
    'saved_balance',l.outstanding_balance,'registration_fee_due',l.registration_fee_due,
    'registration_fee_paid',l.registration_fee_paid,'processing_fee',l.processing_fee,
    'processing_fee_paid',l.processing_fee_paid,
    'repayment_loan_portions',(select coalesce(sum(r.loan_portion),0) from target_repayments r where r.loan_id=l.id),
    'schedule_paid',(select coalesce(sum(s.total_paid),0) from public.loan_schedules s where s.loan_id=l.id),
    'schedule_due',(select coalesce(sum(s.total_due),0) from public.loan_schedules s where s.loan_id=l.id))
from target_loans l join targets t on t.id=l.client_id
union all
select 'REPAYMENT',t.full_name,right(coalesce(r.payment_reference,r.receipt_no),4),
  jsonb_build_object('repayment_id',r.id,'loan_no',r.loan_no,'paid_at',r.payment_date,
    'received',r.amount,'to_loan',r.loan_portion,'to_registration',r.registration_fee_portion,
    'to_processing',r.processing_fee_portion,'to_credit',r.credit_portion,
    'principal',r.principal_portion,'interest',r.interest_portion,
    'recorded_via',case when r.notes ilike 'Matched from suspense%' then 'staff suspense match'
      when r.notes ilike 'Auto-confirmed via Daraja%' then 'automatic Paybill callback'
      when r.notes ilike '[MANUAL_ENTRY]%' then 'manual entry' else 'other' end,
    'sms_balance_after',r.sms_balance_after)
from target_repayments r join targets t on t.id=r.client_id
union all
select 'CHARGE',t.full_name,c.id::text,
  jsonb_build_object('kind',c.charge_type,'loan_id',c.loan_id,'application_id',c.application_id,
    'amount',c.amount,'paid',c.amount_paid,'status',c.status,'source',c.source,
    'created_at',c.created_at)
from target_charges c join targets t on t.id=c.client_id
union all
select 'CHARGE RECEIPT',t.full_name,right(cr.payment_reference,4),
  jsonb_build_object('charge_id',cr.charge_id,'kind',c.charge_type,'amount',cr.amount,
    'method',cr.payment_method,'recorded_at',cr.recorded_at)
from public.nyilora_charge_receipts cr join target_charges c on c.id=cr.charge_id
join targets t on t.id=c.client_id and t.business_id=cr.business_id
union all
select 'SUSPENSE',t.full_name,right(q.trans_id,4),
  jsonb_build_object('queue_id',q.id,'received',q.trans_amount,'received_at',q.created_at,
    'confirmed',q.confirmed,'dismissed',q.dismissed,'review_reason',q.review_reason,
    'loan_id',q.loan_id,'repayment_id',q.repayment_id)
from target_queue q join targets t on t.id=q.client_id
union all
select 'SUSPENSE FEE MATCH',t.full_name,right(m.payment_reference,4),
  jsonb_build_object('match_id',m.id,'amount',m.amount,'matched_at',m.matched_at,
    'allocations',(select coalesce(jsonb_agg(jsonb_build_object('charge_id',a.charge_id,
      'amount',a.amount)),'[]'::jsonb) from public.nyilora_suspense_fee_allocations a
      where a.match_id=m.id and a.business_id=m.business_id))
from public.nyilora_suspense_fee_matches m join targets t
  on t.id=m.client_id and t.business_id=m.business_id
union all
select 'SMS',t.full_name,o.repayment_id::text,
  jsonb_build_object('status',o.status,'queued_at',o.queued_at,'sent_at',o.sent_at,
    'balance_stated',substring(o.message from 'Balance: KES ([0-9,.]+)'))
from public.nyilora_sms_outbox o join targets t
  on t.id=o.client_id and t.business_id=o.business_id
where o.repayment_id is not null and o.queued_at>=date '2026-11-01'
order by client,section,reference;
