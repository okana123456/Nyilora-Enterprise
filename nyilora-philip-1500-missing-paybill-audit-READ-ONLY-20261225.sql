-- READ ONLY. Run in Nyilora's Supabase SQL Editor.
-- This checks the 24 Dec KES 1,500 receipt before any manual reconciliation.
-- Output omits the national ID, full receipt, phone, and SMS content.
with target as (
  select c.id,c.business_id,c.full_name,c.id_number
  from public.loan_clients c
  where c.business_id='BIZ-A1C8E7FBD382'
    and regexp_replace(coalesce(c.id_number,''),'[^0-9]','','g')='25245894'
), rep as (
  select r.* from public.loan_repayments r
  where r.business_id='BIZ-A1C8E7FBD382'
    and (upper(coalesce(r.payment_reference,''))='ULODD6V3UW'
      or upper(coalesce(r.receipt_no,''))='ULODD6V3UW')
), queue as (
  select q.* from public.mpesa_callback_queue q
  where upper(q.trans_id)='ULODD6V3UW'
), manual as (
  select u.* from public.unmatched_payments u
  where upper(u.mpesa_reference)='ULODD6V3UW'
), found as (
  select 'CLIENT'::text section,
    jsonb_build_object('matches',(select count(*) from target),
      'name',(select max(full_name) from target),
      'active_loans',(select count(*) from public.loans l join target c on c.id=l.client_id
        where l.business_id=c.business_id and l.status='active')) details
  union all
  select 'LOAN',jsonb_build_object('loan_no',l.loan_no,'status',l.status,
    'total_payable_kes',l.total_payable,'total_paid_kes',l.total_paid,
    'outstanding_kes',l.outstanding_balance,
    'schedule_paid_kes',(select coalesce(sum(s.total_paid),0) from public.loan_schedules s
      where s.loan_id=l.id),
    'open_fees_kes',(select coalesce(sum(ch.amount-ch.amount_paid),0)
      from public.nyilora_charges ch where ch.business_id=l.business_id
        and ch.client_id=l.client_id and ch.status in ('pending','partially_paid')
        and ch.charge_type in ('registration_fee','processing_fee')
        and (ch.loan_id is null or ch.loan_id=l.id)))
  from public.loans l join target c on c.id=l.client_id and c.business_id=l.business_id
  union all
  select 'CALLBACK QUEUE',jsonb_build_object('receipt_last_four',right(q.trans_id,4),
    'amount_kes',q.trans_amount,'received_kenya',q.created_at at time zone 'Africa/Nairobi',
    'account_matches_client',exists(select 1 from target c
      where regexp_replace(coalesce(q.bill_ref_number,''),'[^0-9]','','g')
        =regexp_replace(coalesce(c.id_number,''),'[^0-9]','','g')),
    'confirmed',q.confirmed,'dismissed',q.dismissed,
    'linked_loan_no',(select l.loan_no from public.loans l where l.id=q.loan_id),
    'linked_repayment',q.repayment_id is not null,
    'review_reason',q.review_reason,'recorded_error',q.recorded_error)
  from queue q
  union all
  select 'REPAYMENT',jsonb_build_object('receipt_last_four',
    right(coalesce(nullif(r.payment_reference,''),r.receipt_no),4),
    'amount_kes',r.amount,'payment_kenya',r.payment_date at time zone 'Africa/Nairobi',
    'loan_no',l.loan_no,'to_loan_kes',r.loan_portion,
    'to_processing_kes',r.processing_fee_portion,
    'to_registration_kes',r.registration_fee_portion,'to_credit_kes',r.credit_portion)
  from rep r left join public.loans l on l.id=r.loan_id
  union all
  select 'UNMATCHED',jsonb_build_object('receipt_last_four',right(u.mpesa_reference,4),
    'amount_kes',u.amount,'resolved',u.resolved,
    'linked_loan_no',(select l.loan_no from public.loans l where l.id=u.loan_id),
    'linked_repayment',u.repayment_id is not null)
  from manual u
  union all
  select 'UNROUTED CALLBACK',jsonb_build_object('receipt_last_four',right(x.trans_id,4),
    'amount_kes',x.amount,'reason',x.reason,'received_kenya',x.received_at at time zone 'Africa/Nairobi')
  from public.nyilora_unrouted_callbacks x where upper(x.trans_id)='ULODD6V3UW'
  union all
  select 'OTHER ALLOCATION',jsonb_build_object('source','fee match','amount_kes',m.amount)
  from public.nyilora_suspense_fee_matches m
  where m.business_id='BIZ-A1C8E7FBD382' and upper(m.payment_reference)='ULODD6V3UW'
  union all
  select 'OTHER ALLOCATION',jsonb_build_object('source','charge receipt','amount_kes',cr.amount)
  from public.nyilora_charge_receipts cr
  where cr.business_id='BIZ-A1C8E7FBD382' and upper(cr.payment_reference)='ULODD6V3UW'
  union all
  select 'OTHER ALLOCATION',jsonb_build_object('source','client excess','amount_kes',e.amount_original)
  from public.nyilora_excess_ledger e
  where e.business_id='BIZ-A1C8E7FBD382' and upper(coalesce(e.payment_reference,''))='ULODD6V3UW'
)
select section,details from found order by section,details::text;
