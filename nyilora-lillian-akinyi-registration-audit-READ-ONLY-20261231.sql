-- READ ONLY. Run in NYILORA Supabase SQL Editor, not Bripta.
-- Does not return the husband's ID, client ID number, phone, or full M-Pesa receipt.
with target as (
  select c.id,c.business_id,c.branch_id,c.full_name,c.id_number
  from public.loan_clients c
  where c.business_id='BIZ-A1C8E7FBD382'
    and c.full_name ilike '%akin%'
    and c.full_name ilike '%onyang%'
    and c.full_name ilike '%lil%'
), recent_queue as (
  select q.* from public.mpesa_callback_queue q
  where q.business_id='BIZ-A1C8E7FBD382'
    and q.created_at >= now()-interval '5 days'
    and q.trans_amount between 1 and 700
    and not coalesce(q.confirmed,false)
    and not coalesce(q.dismissed,false)
  order by q.created_at desc limit 60
), results as (
  select 'CLIENT'::text section,t.id::text record_id,t.full_name::text reference,
    jsonb_build_object('branch_id',t.branch_id,
      'matching_clients',(select count(*) from target)) details
  from target t
  union all
  select 'APPLICATION',a.id::text,a.application_no,
    jsonb_build_object('status',a.status,'applied_amount',a.applied_amount,
      'weeks',a.applied_term_weeks,'created_at',a.created_at)
  from public.loan_applications a join target t
    on t.id=a.client_id and t.business_id=a.business_id
  union all
  select 'LOAN',l.id::text,l.loan_no,
    jsonb_build_object('status',l.status,'principal',l.principal_amount,
      'disbursement_date',l.disbursement_date,'first_due',l.first_repayment_date,
      'balance',l.outstanding_balance,'total_paid',l.total_paid,'application_id',l.application_id)
  from public.loans l join target t
    on t.id=l.client_id and t.business_id=l.business_id
  union all
  select 'FEE',ch.id::text,ch.charge_type,
    jsonb_build_object('amount',ch.amount,'paid',ch.amount_paid,'status',ch.status,
      'source',ch.source,'loan_id',ch.loan_id,'application_id',ch.application_id,
      'branch_id',ch.branch_id)
  from public.nyilora_charges ch join target t
    on t.id=ch.client_id and t.business_id=ch.business_id
  where ch.charge_type in ('registration_fee','processing_fee')
  union all
  select 'PENDING MPESA',q.id::text,right(q.trans_id,4),
    jsonb_build_object('amount',q.trans_amount,
      'received_kenya',q.created_at at time zone 'Africa/Nairobi',
      'account_matches_lillian',exists(select 1 from target t where
        regexp_replace(coalesce(q.bill_ref_number,''),'[^0-9]','','g')<>
          '' and regexp_replace(coalesce(q.bill_ref_number,''),'[^0-9]','','g')=
          regexp_replace(coalesce(t.id_number,''),'[^0-9]','','g')),
      'branch_id',q.branch_id,'review_reason',q.review_reason,
      'already_fee_matched',exists(select 1 from public.nyilora_suspense_fee_matches m
        where m.business_id=q.business_id and upper(m.payment_reference)=upper(q.trans_id)),
      'already_repaid',exists(select 1 from public.loan_repayments r
        where r.business_id=q.business_id and upper(r.payment_reference)=upper(q.trans_id)))
  from recent_queue q
  union all
  select 'MANUAL SUSPENSE',u.id::text,right(coalesce(u.mpesa_reference,''),4),
    jsonb_build_object('amount',u.amount,'received_kenya',u.created_at at time zone 'Africa/Nairobi',
      'branch_id',u.branch_id,'resolved',u.resolved)
  from public.unmatched_payments u
  where u.business_id='BIZ-A1C8E7FBD382'
    and u.created_at>=now()-interval '5 days'
    and u.amount between 1 and 700 and not coalesce(u.resolved,false)
)
select section,record_id,reference,details from results
order by section,reference,record_id;
