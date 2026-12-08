-- READ ONLY. No ID number, phone or full M-Pesa reference is returned.
with loan as (
  select l.* from public.loans l
  join public.loan_clients c on c.id=l.client_id and c.business_id=l.business_id
  where l.business_id='BIZ-A1C8E7FBD382' and l.loan_no='678423'
    and c.full_name ilike '%ngeso%'
), charges as (
  select ch.* from public.nyilora_charges ch join loan l
    on ch.business_id=l.business_id and ch.client_id=l.client_id
  where ch.charge_type in ('registration_fee','processing_fee')
)
select l.loan_no,l.status,l.processing_fee as loan_processing_fee,
  l.processing_fee_paid as loan_processing_fee_paid,
  l.registration_fee_due as loan_registration_fee,
  l.registration_fee_paid as loan_registration_fee_paid,
  (select coalesce(jsonb_agg(jsonb_build_object('type',c.charge_type,
      'source',c.source,'amount',c.amount,'paid',c.amount_paid,
      'status',c.status,'created_at',c.created_at) order by c.created_at),'[]'::jsonb)
    from charges c) as fee_charges,
  (select coalesce(sum(r.processing_fee_portion),0) from public.loan_repayments r
    where r.business_id=l.business_id and r.loan_id=l.id) as processing_from_repayments,
  (select coalesce(sum(r.registration_fee_portion),0) from public.loan_repayments r
    where r.business_id=l.business_id and r.loan_id=l.id) as registration_from_repayments,
  (select coalesce(sum(cr.amount),0) from public.nyilora_charge_receipts cr
    join charges c on c.id=cr.charge_id and c.business_id=cr.business_id) as recorded_charge_receipts,
  (select coalesce(sum(a.amount),0) from public.nyilora_suspense_fee_allocations a
    join charges c on c.id=a.charge_id and c.business_id=a.business_id) as matched_suspense_fees,
  (select count(*) from public.mpesa_callback_queue q
    where q.business_id=l.business_id and q.loan_id=l.id
      and q.confirmed and q.trans_amount in (200,300,400,500,700)) as linked_fee_sized_mpesa_receipts
from loan l;
