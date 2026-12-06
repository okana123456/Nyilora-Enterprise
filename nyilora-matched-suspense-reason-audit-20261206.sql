-- Read-only. Run in Nyilora's Supabase SQL Editor.
-- Groups past staff-matched payments whose Paybill account matched a saved ID.
-- No client, account, phone or full receipt is returned.
with matched as (
  select q.business_id,q.trans_amount,q.review_reason,q.created_at,
         case when regexp_replace(coalesce(paid_client.id_number,''),'[^0-9]','','g') =
                   regexp_replace(coalesce(q.bill_ref_number,''),'[^0-9]','','g')
              then 'Matched to account-ID borrower'
              else 'Matched to a different borrower' end as borrower_match,
         r.amount as recorded_amount,
         coalesce(r.loan_portion,0) as loan_portion,
         coalesce(r.registration_fee_portion,0) as registration_fee_portion,
         coalesce(r.processing_fee_portion,0) as processing_fee_portion,
         coalesce(r.credit_portion,0) as credit_portion
  from public.mpesa_callback_queue q
  join public.loan_repayments r on r.id=q.repayment_id and r.business_id=q.business_id
  left join public.loans l on l.id=r.loan_id and l.business_id=r.business_id
  left join public.loan_clients paid_client on paid_client.id=l.client_id
  where q.created_at >= now()-interval '45 days'
    and r.notes ilike 'Matched from suspense%'
    and length(regexp_replace(coalesce(q.bill_ref_number,''),'[^0-9]','','g')) between 5 and 20
    and exists (
      select 1 from public.loan_clients c
      where c.business_id=q.business_id
        and regexp_replace(coalesce(c.id_number,''),'[^0-9]','','g')=
            regexp_replace(coalesce(q.bill_ref_number,''),'[^0-9]','','g')
    )
), grouped as (
  select business_id,
         borrower_match,
         case when trans_amount in (200,500,700) then 'KES 200/500/700 fee-sized'
              else 'Other amount' end as amount_group,
         case when review_reason ilike 'Possible registration or processing fee%'
                then 'Callback flagged possible fee'
              when review_reason is not null and trim(review_reason)<>''
                then 'Other callback review reason'
              else 'No saved callback reason' end as saved_reason,
         case when registration_fee_portion+processing_fee_portion>0 and loan_portion=0
                then 'Applied to fees only'
              when loan_portion>0 and registration_fee_portion+processing_fee_portion=0
                then 'Applied to loan only'
              when loan_portion>0 and registration_fee_portion+processing_fee_portion>0
                then 'Split between loan and fees'
              else 'Other allocation' end as staff_allocation,
         count(*)::bigint as payments,
         sum(trans_amount)::numeric(16,2) as received_kes,
         sum(loan_portion)::numeric(16,2) as applied_to_loans_kes,
         sum(registration_fee_portion+processing_fee_portion)::numeric(16,2) as applied_to_fees_kes,
         sum(credit_portion)::numeric(16,2) as applied_to_credit_kes,
         min(created_at) as earliest_received,
         max(created_at) as latest_received
  from matched
  group by business_id,borrower_match,amount_group,saved_reason,staff_allocation
)
select * from grouped
order by business_id,payments desc,amount_group,saved_reason,staff_allocation;
