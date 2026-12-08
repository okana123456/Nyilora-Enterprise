-- READ ONLY. Nyilora Enterprise fee settlement inventory.
-- No customer names, IDs, phones or full payment references are returned.
with open_fees as (
  select c.id,c.business_id,c.branch_id,c.client_id,c.loan_id,c.application_id,
    c.charge_type,c.source,c.status,c.amount,c.amount_paid,
    round(c.amount-c.amount_paid,2) as remaining,
    (select coalesce(sum(r.amount),0) from public.nyilora_charge_receipts r
      where r.business_id=c.business_id and r.charge_id=c.id) as receipt_total,
    (select coalesce(sum(a.amount),0) from public.nyilora_suspense_fee_allocations a
      where a.business_id=c.business_id and a.charge_id=c.id) as suspense_allocated,
    (select count(*) from public.nyilora_charges other
      where other.business_id=c.business_id and other.client_id=c.client_id
        and other.charge_type=c.charge_type and other.id<>c.id
        and (other.loan_id is not distinct from c.loan_id
          or other.application_id is not distinct from c.application_id)) as same_slot_other_charges,
    l.processing_fee_paid as loan_processing_paid,
    l.registration_fee_paid as loan_registration_paid
  from public.nyilora_charges c
  left join public.loans l on l.business_id=c.business_id and l.id=c.loan_id
  where c.business_id='BIZ-A1C8E7FBD382'
    and c.charge_type in ('registration_fee','processing_fee')
    and c.status in ('pending','partially_paid') and c.amount>c.amount_paid
)
select 'SUMMARY' as section,charge_type,source,
  count(*)::integer as charges,coalesce(sum(remaining),0) as unpaid_kes,
  jsonb_build_object('charge_receipts',sum(receipt_total),
    'suspense_allocations',sum(suspense_allocated),
    'possible_duplicate_charges',count(*) filter(where same_slot_other_charges>0),
    'loan_fee_already_marked_paid',count(*) filter(where
      (charge_type='processing_fee' and coalesce(loan_processing_paid,0)>=amount)
      or (charge_type='registration_fee' and coalesce(loan_registration_paid,0)>=amount))) as details
from open_fees group by charge_type,source
union all
select 'REVIEW CHARGE',charge_type,source,1,remaining,
  jsonb_build_object('charge_id',id,'amount',amount,'already_paid',amount_paid,
    'status',status,'receipt_total',receipt_total,
    'suspense_allocated',suspense_allocated,
    'same_slot_other_charges',same_slot_other_charges,
    'loan_processing_paid',loan_processing_paid,
    'loan_registration_paid',loan_registration_paid)
from open_fees
where source='manual' or same_slot_other_charges>0
  or receipt_total+suspense_allocated>amount_paid+0.01
  or (charge_type='processing_fee' and amount<>500)
  or (charge_type='registration_fee' and amount<>200)
  or (charge_type='processing_fee' and coalesce(loan_processing_paid,0)>=amount)
  or (charge_type='registration_fee' and coalesce(loan_registration_paid,0)>=amount)
order by section,charge_type,source,unpaid_kes desc;
