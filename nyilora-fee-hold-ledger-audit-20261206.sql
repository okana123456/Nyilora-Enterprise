-- Read-only. Run in Nyilora's Supabase SQL Editor.
-- Checks the 12 fee-sized payments that were held and later matched to loans.
-- The output hides names, phone numbers, national IDs and full receipts.
with held as (
  select q.business_id,q.trans_id,q.trans_amount,q.created_at,
         l.client_id,l.id as matched_loan_id
  from public.mpesa_callback_queue q
  join public.loan_repayments r on r.id=q.repayment_id and r.business_id=q.business_id
  join public.loans l on l.id=r.loan_id and l.business_id=q.business_id
  where q.created_at >= now()-interval '45 days'
    and q.review_reason ilike 'Possible registration or processing fee%'
    and q.trans_amount in (200,500,700)
    and r.notes ilike 'Matched from suspense%'
    and coalesce(r.loan_portion,0)>0
), fee_state as (
  select h.*,
    (select count(*) from public.nyilora_charges c
       where c.business_id=h.business_id and c.client_id=h.client_id
         and c.charge_type='registration_fee') as registration_charge_count,
    (select coalesce(sum(greatest(c.amount-c.amount_paid,0)),0) from public.nyilora_charges c
       where c.business_id=h.business_id and c.client_id=h.client_id
         and c.charge_type='registration_fee' and c.status in ('pending','partially_paid')) as registration_open_now,
    (select coalesce(sum(greatest(c.amount-c.amount_paid,0)),0) from public.nyilora_charges c
       where c.business_id=h.business_id and c.client_id=h.client_id
         and c.charge_type='processing_fee' and c.loan_id=h.matched_loan_id
         and c.status in ('pending','partially_paid')) as current_loan_processing_open_now,
    (select coalesce(sum(greatest(c.amount-c.amount_paid,0)),0) from public.nyilora_charges c
       where c.business_id=h.business_id and c.client_id=h.client_id
         and c.charge_type='processing_fee' and c.loan_id is distinct from h.matched_loan_id
         and c.status in ('pending','partially_paid')) as other_loan_processing_open_now,
    (select coalesce(sum(cr.amount),0) from public.nyilora_charge_receipts cr
       join public.nyilora_charges c on c.id=cr.charge_id
       where c.business_id=h.business_id and c.client_id=h.client_id
         and c.charge_type='registration_fee' and cr.recorded_at<h.created_at) as registration_charge_receipts_before,
    (select coalesce(sum(cr.amount),0) from public.nyilora_charge_receipts cr
       join public.nyilora_charges c on c.id=cr.charge_id
       where c.business_id=h.business_id and c.client_id=h.client_id
         and c.charge_type='processing_fee' and c.loan_id=h.matched_loan_id
         and cr.recorded_at<h.created_at) as current_processing_receipts_before,
    (select coalesce(sum(r2.registration_fee_portion),0) from public.loan_repayments r2
       join public.loans l2 on l2.id=r2.loan_id
       where l2.business_id=h.business_id and l2.client_id=h.client_id
         and r2.payment_date<h.created_at) as registration_repayment_portions_before,
    (select coalesce(sum(r2.processing_fee_portion),0) from public.loan_repayments r2
       where r2.business_id=h.business_id and r2.loan_id=h.matched_loan_id
         and r2.payment_date<h.created_at) as current_processing_repayment_portions_before
  from held h
)
select business_id,right(trans_id,4) as receipt_last_four,trans_amount as payment_kes,
       created_at as received_at,registration_charge_count,
       registration_open_now,current_loan_processing_open_now,
       other_loan_processing_open_now,
       registration_charge_receipts_before,current_processing_receipts_before,
       registration_repayment_portions_before,current_processing_repayment_portions_before
from fee_state
order by received_at desc;
