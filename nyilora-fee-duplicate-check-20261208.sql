-- READ ONLY. Check the two processing charges flagged by the fee inventory.
-- No customer names, IDs, phones or payment references are returned.
with flagged as (
  select c.* from public.nyilora_charges c
  where c.business_id='BIZ-A1C8E7FBD382'
    and c.id in ('b91adb8a-b99b-46fa-ad54-6a310d6024a8',
                 '810ee962-8393-41b2-aec3-f036e86ba23d')
), related as (
  select c.* from public.nyilora_charges c
  where c.business_id='BIZ-A1C8E7FBD382'
    and c.client_id in (select client_id from flagged)
    and c.charge_type in ('registration_fee','processing_fee')
)
select c.id as charge_id,c.client_id,c.charge_type,c.source,c.status,
  c.amount,c.amount_paid,c.charge_date,c.created_at,
  c.loan_id,l.loan_no,c.application_id,a.application_no,
  (select count(*) from public.loans x where x.business_id=c.business_id
     and x.client_id=c.client_id) as client_loan_count,
  (select coalesce(sum(r.processing_fee_portion),0) from public.loan_repayments r
     where r.business_id=c.business_id and r.loan_id=c.loan_id) as loan_processing_in_repayments,
  (select coalesce(sum(r.registration_fee_portion),0) from public.loan_repayments r
     where r.business_id=c.business_id and r.loan_id=c.loan_id) as loan_registration_in_repayments,
  (select count(*) from public.nyilora_charges oc
     where oc.business_id=c.business_id
       and oc.charge_type in ('registration_fee','processing_fee')
       and oc.status in ('pending','partially_paid') and oc.amount>oc.amount_paid
       and exists(select 1 from public.loan_repayments r
         join public.loans rl on rl.id=r.loan_id and rl.business_id=r.business_id
         where r.business_id=oc.business_id and rl.client_id=oc.client_id
           and (case when oc.charge_type='registration_fee'
             then r.registration_fee_portion else r.processing_fee_portion end)>0))
    as open_charges_with_fee_repayments_any_loan
from related c
left join public.loans l on l.id=c.loan_id and l.business_id=c.business_id
left join public.loan_applications a on a.id=c.application_id and a.business_id=c.business_id
order by c.client_id,c.created_at,c.id;
