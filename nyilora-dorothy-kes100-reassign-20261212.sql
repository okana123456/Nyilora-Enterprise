-- NYILORA ENTERPRISE ONLY. One-time correction of a KES 100 M-Pesa receipt
-- matched to Dorothy Akoth Omolo's loan 587961 instead of Akinyi Dorothy's
-- loan 855647. Run the ENTIRE file in Nyilora's Supabase SQL Editor.
-- Every precondition must still match the 12 Dec audit. Any error rolls back
-- the entire transaction; do not remove the guards or run part of this file.
-- No new cash or M-Pesa receipt is created. The already-sent incorrect SMS is
-- retained under its original recipient, but detached from the corrected
-- repayment. Staff should communicate corrected balances separately.
begin;
do $$
declare
  v_business constant text := 'BIZ-A1C8E7FBD382';
  v_from public.loans%rowtype;
  v_to public.loans%rowtype;
  v_payment public.loan_repayments%rowtype;
  v_callback public.mpesa_callback_queue%rowtype;
  v_sms public.nyilora_sms_outbox%rowtype;
  v_from_schedule public.loan_schedules%rowtype;
  v_to_schedule public.loan_schedules%rowtype;
  v_rows integer;
begin
  perform pg_advisory_xact_lock(hashtext('nyilora-dorothy-kes100-20261212'));

  select * into v_from from public.loans
    where business_id=v_business
      and id='945c3fed-bcbe-4a8c-960f-d543538d884d'::uuid for update;
  select * into v_to from public.loans
    where business_id=v_business
      and id='7383b900-17e9-413c-8e0b-7a874b08c7b6'::uuid for update;
  select * into v_payment from public.loan_repayments
    where business_id=v_business
      and id='87f4f6a4-c894-4ccd-8736-fbb54fd8e8f6'::uuid for update;
  select * into v_callback from public.mpesa_callback_queue
    where business_id=v_business
      and id='7c3ed1a7-0c53-4c16-b980-b84e87b96109'::uuid for update;
  select * into v_sms from public.nyilora_sms_outbox
    where business_id=v_business
      and id='0a7b4075-e12f-43a1-90ab-17ddc6b4bb1b'::uuid for update;
  select * into v_from_schedule from public.loan_schedules
    where business_id=v_business
      and id='0dd8a739-f89e-4b35-90b9-48e46283514a'::uuid for update;
  select * into v_to_schedule from public.loan_schedules
    where business_id=v_business
      and id='2a5053c9-7f83-46e3-a55d-39bca727e501'::uuid for update;

  if v_from.id is null or v_to.id is null or v_payment.id is null
    or v_callback.id is null or v_sms.id is null
    or v_from_schedule.id is null or v_to_schedule.id is null
    or v_from.loan_no<>'587961' or v_to.loan_no<>'855647'
    or v_from.client_id<>'71c4d423-0d4b-49e5-a4ea-8f9b6473fff4'::uuid
    or v_to.client_id<>'66e57de2-cff0-46f3-b4ec-2dcd946266f3'::uuid
    or v_from.branch_id<>v_to.branch_id
    or v_from.status<>'active' or v_to.status<>'active'
    or v_from.total_payable<>6000 or v_to.total_payable<>6000
    or v_from.total_interest<>1000 or v_to.total_interest<>1000
    or v_from.total_paid<>1000 or v_from.outstanding_balance<>5000
    or v_to.total_paid<>400 or v_to.outstanding_balance<>5600
    or v_from.arrears_amount<>500 or v_from.overdue_days<>6
    or v_to.arrears_amount<>0 or v_to.overdue_days<>0
    or v_payment.loan_id<>v_from.id or v_payment.amount<>100
    or v_payment.loan_portion<>100 or v_payment.principal_portion<>83.33
    or v_payment.interest_portion<>16.67
    or v_payment.penalty_portion<>0 or v_payment.registration_fee_portion<>0
    or v_payment.processing_fee_portion<>0 or v_payment.credit_portion<>0
    or v_payment.sms_balance_after<>5200
    or v_payment.branch_id<>v_from.branch_id
    or lower(v_payment.payment_method) not in ('mpesa','m-pesa')
    or right(coalesce(v_payment.payment_reference,''),4)<>'KJQ7'
    or v_callback.trans_amount<>100 or not v_callback.confirmed
    or v_callback.loan_id<>v_from.id or v_callback.repayment_id<>v_payment.id
    or upper(v_callback.trans_id)<>upper(v_payment.payment_reference)
    or v_sms.repayment_id<>v_payment.id or v_sms.loan_id<>v_from.id
    or v_sms.client_id<>v_from.client_id or v_sms.status<>'sent'
    or v_from_schedule.loan_id<>v_from.id or v_from_schedule.installment_no<>1
    or v_from_schedule.total_due<>1500 or v_from_schedule.total_paid<>1000
    or v_from_schedule.status<>'overdue'
    or v_to_schedule.loan_id<>v_to.id or v_to_schedule.installment_no<>1
    or v_to_schedule.total_due<>1500 or v_to_schedule.total_paid<>400
    or v_to_schedule.status<>'partial' then
    raise exception 'Dorothy payment, loan, callback, SMS or schedule changed; nothing was corrected';
  end if;

  if (select coalesce(sum(r.loan_portion),0) from public.loan_repayments r
      where r.business_id=v_business and r.loan_id=v_from.id)<>1000
    or (select coalesce(sum(r.loan_portion),0) from public.loan_repayments r
      where r.business_id=v_business and r.loan_id=v_to.id)<>400
    or (select coalesce(sum(s.total_paid),0) from public.loan_schedules s
      where s.business_id=v_business and s.loan_id=v_from.id)<>1000
    or (select coalesce(sum(s.total_paid),0) from public.loan_schedules s
      where s.business_id=v_business and s.loan_id=v_to.id)<>400
    or (select count(*) from public.nyilora_accounting_entries e
      where e.business_id=v_business and e.source_table='loan_repayments'
        and e.source_id=v_payment.id::text)<>5
    or not exists(select 1 from public.nyilora_accounting_entries e
      where e.business_id=v_business and e.source_table='loan_repayments'
        and e.source_id=v_payment.id::text and e.entry_key='principal'
        and e.account_code='1100' and e.credit=83.33 and e.debit=0)
    or not exists(select 1 from public.nyilora_accounting_entries e
      where e.business_id=v_business and e.source_table='loan_repayments'
        and e.source_id=v_payment.id::text and e.entry_key='interest'
        and e.account_code='4000' and e.credit=16.67 and e.debit=0)
    or exists(select 1 from public.nyilora_accounting_entries e
      where e.business_id=v_business and e.source_table='loan_repayments'
        and e.source_id=v_payment.id::text
        and (e.loan_id is distinct from v_from.id or e.branch_id<>v_from.branch_id))
    or exists(select 1 from public.journal_entries j
      where j.business_id=v_business and j.ref=v_payment.receipt_no)
    or exists(select 1 from public.nyilora_domain_audit a
      where a.business_id=v_business and a.action='dorothy_kes100_wrong_loan_reassigned_20261212'
        and a.entity_id=v_payment.id::text) then
    raise exception 'Dorothy repayment sums, accounting or correction history changed; nothing was corrected';
  end if;

  -- There was one later payment on each loan. Preserve its receipt and
  -- allocation, while correcting its saved post-payment balance if present.
  if not exists(select 1 from public.loan_repayments r
      where r.business_id=v_business and r.loan_id=v_from.id
        and r.id='03f42bb8-57fa-41e0-bba3-27c99b723c03'::uuid
        and r.amount=200 and r.loan_portion=200
        and r.created_at>v_payment.created_at
        and (r.sms_balance_after is null or r.sms_balance_after=5000))
    or not exists(select 1 from public.loan_repayments r
      where r.business_id=v_business and r.loan_id=v_to.id
        and r.id='9a25999a-4a73-4962-9d8d-49ee52d5c988'::uuid
        and r.amount=400 and r.loan_portion=400
        and r.created_at>v_payment.created_at
        and (r.sms_balance_after is null or r.sms_balance_after=5600))
    or (select count(*) from public.loan_repayments r
      where r.business_id=v_business and r.loan_id=v_from.id
        and r.created_at>v_payment.created_at)<>1
    or (select count(*) from public.loan_repayments r
      where r.business_id=v_business and r.loan_id=v_to.id
        and r.created_at>v_payment.created_at)<>1 then
    raise exception 'A later Dorothy payment changed; nothing was corrected';
  end if;

  -- Keep the original sent SMS with its actual recipient as historical
  -- evidence. It must not appear as a message to Akinyi after reassignment.
  update public.nyilora_sms_outbox set repayment_id=null
    where id=v_sms.id and business_id=v_business and repayment_id=v_payment.id;

  update public.loan_repayments
    set loan_id=v_to.id,sms_balance_after=5900,
      notes=concat_ws(' | ',notes,
        'Corrected 12 Dec 2026: KES 100 suspense receipt reassigned to loan 855647; original SMS was sent to loan 587961'),
      updated_at=now()
    where id=v_payment.id and business_id=v_business and loan_id=v_from.id;

  update public.nyilora_accounting_entries set loan_id=v_to.id
    where business_id=v_business and source_table='loan_repayments'
      and source_id=v_payment.id::text and loan_id=v_from.id;
  get diagnostics v_rows=row_count;
  if v_rows<>5 then raise exception 'Expected five repayment accounting entries'; end if;

  update public.mpesa_callback_queue set loan_id=v_to.id,updated_at=now()
    where id=v_callback.id and business_id=v_business
      and repayment_id=v_payment.id and loan_id=v_from.id;

  update public.loan_schedules set total_paid=total_paid-100,updated_at=now()
    where id=v_from_schedule.id and business_id=v_business and loan_id=v_from.id;
  update public.loan_schedules set total_paid=total_paid+100,updated_at=now()
    where id=v_to_schedule.id and business_id=v_business and loan_id=v_to.id;

  update public.loans set total_paid=total_paid-100,
      outstanding_balance=outstanding_balance+100,
      arrears_amount=600,updated_at=now()
    where id=v_from.id and business_id=v_business;
  update public.loans set total_paid=total_paid+100,
      outstanding_balance=outstanding_balance-100,updated_at=now()
    where id=v_to.id and business_id=v_business;

  update public.loan_repayments set sms_balance_after=5100,updated_at=now()
    where id='03f42bb8-57fa-41e0-bba3-27c99b723c03'::uuid
      and business_id=v_business and sms_balance_after=5000;
  update public.loan_repayments set sms_balance_after=5500,updated_at=now()
    where id='9a25999a-4a73-4962-9d8d-49ee52d5c988'::uuid
      and business_id=v_business and sms_balance_after=5600;

  insert into public.nyilora_domain_audit
    (business_id,branch_id,actor_staff_id,action,entity_type,entity_id,old_value,new_value)
  values(v_business,v_from.branch_id,null,
    'dorothy_kes100_wrong_loan_reassigned_20261212','loan_repayments',v_payment.id::text,
    jsonb_build_object('loan_id',v_from.id,'loan_no',v_from.loan_no,
      'client_id',v_from.client_id,'loan_paid',1000,'loan_balance',5000,
      'sms_id',v_sms.id,'sms_status','sent'),
    jsonb_build_object('loan_id',v_to.id,'loan_no',v_to.loan_no,
      'client_id',v_to.client_id,'loan_paid',500,'loan_balance',5500,
      'receipt_last_four','KJQ7','sms_preserved_with_original_recipient',true));

  if (select l.total_paid from public.loans l where l.id=v_from.id)<>900
    or (select l.outstanding_balance from public.loans l where l.id=v_from.id)<>5100
    or (select l.arrears_amount from public.loans l where l.id=v_from.id)<>600
    or (select l.total_paid from public.loans l where l.id=v_to.id)<>500
    or (select l.outstanding_balance from public.loans l where l.id=v_to.id)<>5500
    or (select s.total_paid from public.loan_schedules s where s.id=v_from_schedule.id)<>900
    or (select s.total_paid from public.loan_schedules s where s.id=v_to_schedule.id)<>500
    or (select r.loan_id from public.loan_repayments r where r.id=v_payment.id)<>v_to.id
    or (select q.loan_id from public.mpesa_callback_queue q where q.id=v_callback.id)<>v_to.id
    or (select o.repayment_id from public.nyilora_sms_outbox o where o.id=v_sms.id) is not null
    or (select count(*) from public.nyilora_accounting_entries e
      where e.business_id=v_business and e.source_table='loan_repayments'
        and e.source_id=v_payment.id::text and e.loan_id=v_to.id)<>5
    or (select coalesce(sum(r.loan_portion),0) from public.loan_repayments r
      where r.business_id=v_business and r.loan_id=v_from.id)<>900
    or (select coalesce(sum(r.loan_portion),0) from public.loan_repayments r
      where r.business_id=v_business and r.loan_id=v_to.id)<>500 then
    raise exception 'Dorothy correction did not reconcile; all changes rolled back';
  end if;
end $$;
commit;

select c.full_name,l.loan_no,l.status,l.total_payable,l.total_paid,
  l.outstanding_balance,l.arrears_amount,
  (select coalesce(sum(s.total_paid),0) from public.loan_schedules s
    where s.business_id=l.business_id and s.loan_id=l.id) as schedule_paid,
  (select coalesce(sum(r.loan_portion),0) from public.loan_repayments r
    where r.business_id=l.business_id and r.loan_id=l.id) as repayment_loan_total
from public.loans l
join public.loan_clients c on c.id=l.client_id and c.business_id=l.business_id
where l.business_id='BIZ-A1C8E7FBD382'
  and l.id in ('945c3fed-bcbe-4a8c-960f-d543538d884d'::uuid,
               '7383b900-17e9-413c-8e0b-7a874b08c7b6'::uuid)
order by l.loan_no;
