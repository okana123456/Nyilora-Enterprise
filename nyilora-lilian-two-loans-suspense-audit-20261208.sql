-- READ ONLY. Run in NYILORA Supabase SQL Editor.
-- Checks Lilian's old and new loans, fees, and the pending KES 300/500 payments.
-- Does not return national ID, phone, full receipt, payer name, or SMS text.
with client as (
  select c.id,c.business_id,c.branch_id,c.full_name,c.id_number,c.phone
  from public.loan_clients c
  where c.business_id='BIZ-A1C8E7FBD382'
    and lower(c.full_name) like '%lilian%atieno%onyango%'
), loans as (
  select l.* from public.loans l join client c
    on c.id=l.client_id and c.business_id=l.business_id
), applications as (
  select a.* from public.loan_applications a join client c
    on c.id=a.client_id and c.business_id=a.business_id
), repayments as (
  select r.*,l.loan_no from public.loan_repayments r join loans l
    on l.id=r.loan_id and l.business_id=r.business_id
), charges as (
  select ch.* from public.nyilora_charges ch join client c
    on c.id=ch.client_id and c.business_id=ch.business_id
), pending as (
  select q.*,
    exists(select 1 from client c where c.business_id=q.business_id
      and length(regexp_replace(coalesce(c.id_number,''),'[^0-9]','','g'))>0
      and regexp_replace(coalesce(q.bill_ref_number,''),'[^0-9]','','g')
          =regexp_replace(coalesce(c.id_number,''),'[^0-9]','','g')) as account_matches,
    exists(select 1 from client c where c.business_id=q.business_id
      and length(regexp_replace(coalesce(c.phone,''),'[^0-9]','','g'))>=9
      and right(regexp_replace(coalesce(q.msisdn,''),'[^0-9]','','g'),9)
          =right(regexp_replace(coalesce(c.phone,''),'[^0-9]','','g'),9)) as phone_matches,
    exists(select 1 from client c where c.business_id=q.business_id
      and upper(coalesce(q.first_name,'')) like '%LILIAN%') as first_name_matches
  from public.mpesa_callback_queue q
  where q.business_id='BIZ-A1C8E7FBD382'
    and q.created_at>=date '2026-12-01'
    and q.trans_amount in (300,500)
    and not q.confirmed and not q.dismissed
), results as (
  select 'CLIENT COUNT' as section,'Lilian Atieno Onyango' as reference,
    jsonb_build_object('matching_clients',(select count(*) from client),
      'loans',(select count(*) from loans),
      'applications',(select count(*) from applications)) as details
  union all
  select 'APPLICATION',a.application_no,
    jsonb_build_object('id',a.id,'status',a.status,'loan_type',a.loan_type,
      'amount',a.applied_amount,'weeks',a.applied_term_weeks,
      'application_date',a.application_date,'approved_at',a.approved_at,
      'linked_loan',(select l.loan_no from loans l where l.application_id=a.id limit 1))
  from applications a
  union all
  select 'LOAN',l.loan_no,
    jsonb_build_object('id',l.id,'application_id',l.application_id,'loan_type',l.loan_type,
      'status',l.status,'disbursed_at',l.disbursement_date,
      'principal',l.principal_amount,'disbursed',l.disbursed_amount,
      'rate',l.interest_rate,'weeks',l.term_weeks,'interest',l.total_interest,
      'total_payable',l.total_payable,'saved_paid',l.total_paid,
      'saved_balance',l.outstanding_balance,'weekly_installment',l.weekly_installment,
      'fee_due',l.processing_fee,'fee_paid',l.processing_fee_paid,
      'registration_due',l.registration_fee_due,
      'registration_paid',l.registration_fee_paid,
      'repayment_loan_sum',(select coalesce(sum(r.loan_portion),0) from repayments r where r.loan_id=l.id),
      'repayment_fee_sum',(select coalesce(sum(r.processing_fee_portion+r.registration_fee_portion),0)
         from repayments r where r.loan_id=l.id),
      'schedule_paid',(select coalesce(sum(s.total_paid),0) from public.loan_schedules s where s.loan_id=l.id),
      'schedule_due',(select coalesce(sum(s.total_due),0) from public.loan_schedules s where s.loan_id=l.id),
      'installments',(select count(*) from public.loan_schedules s where s.loan_id=l.id))
  from loans l
  union all
  select 'REPAYMENT',r.loan_no||' / '||right(coalesce(r.payment_reference,r.receipt_no),4),
    jsonb_build_object('id',r.id,'date_kenya',r.payment_date at time zone 'Africa/Nairobi',
      'received',r.amount,'to_loan',r.loan_portion,
      'to_processing',r.processing_fee_portion,'to_registration',r.registration_fee_portion,
      'to_credit',r.credit_portion,'principal',r.principal_portion,'interest',r.interest_portion,
      'sms_balance_after',r.sms_balance_after)
  from repayments r where r.payment_date>=date '2026-11-27'
  union all
  select 'SCHEDULE',l.loan_no||' / week '||s.installment_no,
    jsonb_build_object('due_date',s.due_date,'due',s.total_due,
      'paid',s.total_paid,'status',s.status)
  from public.loan_schedules s join loans l
    on l.id=s.loan_id and l.business_id=s.business_id
  union all
  select 'CHARGE',ch.id::text,
    jsonb_build_object('type',ch.charge_type,'source',ch.source,'amount',ch.amount,
      'paid',ch.amount_paid,'status',ch.status,'loan_id',ch.loan_id,
      'application_id',ch.application_id,'created_at',ch.created_at)
  from charges ch where ch.charge_type in ('registration_fee','processing_fee')
  union all
  select 'FEE MATCH',right(m.payment_reference,4),
    jsonb_build_object('amount',m.amount,'matched_at',m.matched_at,
      'allocations',(select jsonb_agg(jsonb_build_object('type',ch.charge_type,
        'charge_id',ch.id,'amount',fa.amount))
        from public.nyilora_suspense_fee_allocations fa
        join charges ch on ch.id=fa.charge_id and ch.business_id=fa.business_id
        where fa.match_id=m.id and fa.business_id=m.business_id))
  from public.nyilora_suspense_fee_matches m join client c
    on c.id=m.client_id and c.business_id=m.business_id
  union all
  select 'PENDING MPESA',right(p.trans_id,4),
    jsonb_build_object('amount',p.trans_amount,
      'received_kenya',p.created_at at time zone 'Africa/Nairobi',
      'account_matches_lilian',p.account_matches,'phone_matches_lilian',p.phone_matches,
      'payer_first_name_matches',p.first_name_matches,
      'linked_loan',p.loan_id,'linked_repayment',p.repayment_id,
      'manual_suspense_copy',exists(select 1 from public.unmatched_payments u
        where u.business_id=p.business_id and upper(u.mpesa_reference)=upper(p.trans_id)))
  from pending p
  where p.account_matches or p.phone_matches or p.first_name_matches
    or right(p.trans_id,4)='0SRD'
    or (p.trans_amount=300 and p.created_at>=date '2026-12-07')
  union all
  select 'PENDING MPESA COUNT','KES 300 or 500 since 1 Dec',
    jsonb_build_object('all_pending',(select count(*) from pending),
      'account_matches',(select count(*) from pending where account_matches),
      'phone_matches',(select count(*) from pending where phone_matches),
      'first_name_matches',(select count(*) from pending where first_name_matches))
)
select section,reference,details from results order by section,reference;
