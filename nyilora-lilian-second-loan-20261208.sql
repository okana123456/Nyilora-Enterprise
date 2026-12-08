-- NYILORA ENTERPRISE ONLY. One-time recording of Lilian's already-disbursed
-- second loan and two already-received M-Pesa payments. Run the entire file
-- in Nyilora Supabase SQL Editor. Any failed check rolls back everything.
-- No new cash disbursement or M-Pesa collection is initiated by this SQL.
begin;

-- The earlier single-business charge triggers reject the actual Nyilora
-- Enterprise business ID. Make these existing checks tenant aware first.
create or replace function public.nyilora_check_new_charge()
returns trigger language plpgsql set search_path=public as $$
begin
  if new.status<>'pending' or new.amount_paid<>0 then
    raise exception 'New charges must start pending with zero paid';
  end if;
  if not exists(select 1 from public.loan_clients c where c.id=new.client_id
    and c.business_id=new.business_id and c.branch_id=new.branch_id) then
    raise exception 'Charge client is outside its business or branch';
  end if;
  if new.loan_id is not null and not exists(select 1 from public.loans l
    where l.id=new.loan_id and l.client_id=new.client_id
      and l.business_id=new.business_id and l.branch_id=new.branch_id) then
    raise exception 'Charge loan does not match client';
  end if;
  return new;
end $$;

create or replace function public.nyilora_post_new_charge_journal()
returns trigger language plpgsql security definer set search_path=public as $$
declare v_code text; v_name text;
begin
  v_code:=case new.charge_type when 'processing_fee' then '4020'
    when 'registration_fee' then '4030' when 'penalty' then '4010' else '4040' end;
  v_name:=case new.charge_type when 'processing_fee' then 'Processing Fee Income'
    when 'registration_fee' then 'Registration Fee Income'
    when 'penalty' then 'Penalty Income' else 'Other Charges Income' end;
  insert into public.nyilora_accounting_entries
    (business_id,branch_id,entry_date,account_code,account_name,account_type,
     debit,credit,description,source_table,source_id,entry_key,loan_id,created_by)
  values
    (new.business_id,new.branch_id,new.charge_date,'1150','Client Charges Receivable','asset',
      new.amount,0,new.description,'nyilora_charges',new.id::text,'charge_receivable',new.loan_id,new.created_by),
    (new.business_id,new.branch_id,new.charge_date,v_code,v_name,'income',
      0,new.amount,new.description,'nyilora_charges',new.id::text,'charge_income',new.loan_id,new.created_by)
  on conflict (business_id,source_table,source_id,entry_key) do nothing;
  return new;
end $$;

do $$
declare
  v_biz constant text := 'BIZ-A1C8E7FBD382';
  v_first public.loans%rowtype;
  v_client public.loan_clients%rowtype;
  v_fee public.mpesa_callback_queue%rowtype;
  v_payment public.mpesa_callback_queue%rowtype;
  v_product public.loan_products%rowtype;
  v_staff uuid;
  v_app uuid;
  v_charge uuid;
  v_loan uuid;
  v_match uuid;
  v_allocation uuid;
  v_repayment uuid;
  v_cash_account text;
  v_cash_name text;
  v_count integer;
  v_due numeric(16,2);
  v_oldest date;
begin
  perform pg_advisory_xact_lock(hashtext('nyilora-lilian-second-loan-20261208'));
  if not exists(select 1 from pg_trigger where tgname='nyilora_require_paid_fees_before_loan_trg'
    and not tgisinternal) then
    raise exception 'The fee-before-disbursement migration is missing';
  end if;
  select * into v_first from public.loans
    where id='dbc4abfb-a127-4450-bb33-533573345cc2' and business_id=v_biz for update;
  if v_first.id is null or v_first.loan_no<>'918634' or v_first.status<>'completed'
    or v_first.principal_amount<>4000 or v_first.total_payable<>5250
    or v_first.total_paid<>5250 or v_first.outstanding_balance<>0
    or (select coalesce(sum(r.loan_portion),0) from public.loan_repayments r
      where r.business_id=v_biz and r.loan_id=v_first.id)<>5250
    or (select count(*) from public.loans l where l.business_id=v_biz
      and l.client_id=v_first.client_id)<>1
    or (select count(*) from public.loan_applications a where a.business_id=v_biz
      and a.client_id=v_first.client_id)<>1 then
    raise exception 'Lilian first-loan or second-loan state changed; nothing was recorded';
  end if;
  select * into v_client from public.loan_clients where id=v_first.client_id
    and business_id=v_biz and branch_id=v_first.branch_id for update;
  if v_client.id is null or lower(regexp_replace(trim(v_client.full_name),'\s+',' ','g'))
      <> 'lilian atieno onyango' then
    raise exception 'Lilian client identity or branch changed';
  end if;
  v_staff:=coalesce(v_first.loan_officer_id,v_client.loan_officer_id);
  if v_staff is null or not exists(select 1 from public.loan_staff s
    where s.id=v_staff and s.business_id=v_biz and s.branch_id=v_client.branch_id) then
    raise exception 'A valid Nyilora loan officer is required';
  end if;
  select * into v_product from public.loan_products p
    where p.business_id=v_biz and lower(trim(p.name))='wima' and p.is_active
      and p.min_amount<=5000 and p.max_amount>=5000 and p.max_term_weeks>=4;
  if v_product.id is null then raise exception 'Active Wima product is unavailable'; end if;

  select count(*) into v_count from public.mpesa_callback_queue q
    where q.business_id=v_biz and right(upper(q.trans_id),4)='0SRD'
      and q.trans_amount=500 and q.created_at::date=date '2026-12-02'
      and not q.confirmed and not q.dismissed and q.loan_id is null
      and q.repayment_id is null;
  if v_count<>1 then raise exception 'KES 500 receipt is unavailable or ambiguous'; end if;
  select * into v_fee from public.mpesa_callback_queue q
    where q.business_id=v_biz and right(upper(q.trans_id),4)='0SRD'
      and q.trans_amount=500 and q.created_at::date=date '2026-12-02'
      and not q.confirmed and not q.dismissed and q.loan_id is null
      and q.repayment_id is null for update;
  select count(*) into v_count from public.mpesa_callback_queue q
    where q.business_id=v_biz and right(upper(q.trans_id),4)='T8EZ'
      and q.trans_amount=300 and q.created_at::date=date '2026-12-07'
      and not q.confirmed and not q.dismissed and q.loan_id is null
      and q.repayment_id is null;
  if v_count<>1 then raise exception 'KES 300 receipt is unavailable or ambiguous'; end if;
  select * into v_payment from public.mpesa_callback_queue q
    where q.business_id=v_biz and right(upper(q.trans_id),4)='T8EZ'
      and q.trans_amount=300 and q.created_at::date=date '2026-12-07'
      and not q.confirmed and not q.dismissed and q.loan_id is null
      and q.repayment_id is null for update;
  if exists(select 1 from public.loan_repayments r where r.business_id=v_biz
      and upper(r.payment_reference) in (upper(v_fee.trans_id),upper(v_payment.trans_id)))
    or exists(select 1 from public.nyilora_suspense_fee_matches m where m.business_id=v_biz
      and upper(m.payment_reference) in (upper(v_fee.trans_id),upper(v_payment.trans_id)))
    or exists(select 1 from public.nyilora_charge_receipts cr where cr.business_id=v_biz
      and upper(cr.payment_reference) in (upper(v_fee.trans_id),upper(v_payment.trans_id)))
    or exists(select 1 from public.unmatched_payments u where u.business_id=v_biz
      and upper(u.mpesa_reference) in (upper(v_fee.trans_id),upper(v_payment.trans_id))
      and (u.resolved or u.dismissed or u.repayment_id is not null)) then
    raise exception 'One of the M-Pesa receipts was already used';
  end if;
  if exists(select 1 from public.loan_applications where application_no='LIL-20261202-R')
    or exists(select 1 from public.loans where loan_no='LIL-20261202-02') then
    raise exception 'Second loan reference already exists; review before rerunning';
  end if;
  insert into public.loan_applications
    (business_id,branch_id,client_id,loan_officer_id,product_id,application_no,
     applied_amount,applied_term_weeks,purpose,status,loan_type,application_date,
     approved_at,notes)
  values(v_biz,v_client.branch_id,v_client.id,v_staff,v_product.id,'LIL-20261202-R',
    5000,4,'Repeat loan; historical cash disbursement','approved','repeat_loan',
    date '2026-12-02',now(),
    'Recorded from owner-confirmed 2 Dec cash disbursement; KES 220 daily for 28 days')
  returning id into v_app;
  insert into public.nyilora_charges
    (business_id,branch_id,client_id,application_id,charge_type,description,
     amount,amount_paid,status,source,charge_date,created_by)
  values(v_biz,v_client.branch_id,v_client.id,v_app,'processing_fee',
    'Repeat-loan processing fee',500,0,'pending','system',date '2026-12-02',v_staff)
  returning id into v_charge;
  insert into public.nyilora_suspense_fee_matches
    (business_id,branch_id,source_type,source_id,client_id,payment_reference,amount,matched_by)
  values(v_biz,v_client.branch_id,'mpesa',v_fee.id,v_client.id,v_fee.trans_id,500,v_staff)
  returning id into v_match;
  insert into public.nyilora_suspense_fee_allocations
    (business_id,branch_id,match_id,charge_id,amount)
  values(v_biz,v_client.branch_id,v_match,v_charge,500)
  returning id into v_allocation;
  update public.nyilora_charges set amount_paid=500,status='paid',settled_at=now(),
    settled_by=v_staff,settlement_note='M-Pesa receipt ending 0SRD',updated_at=now()
    where id=v_charge and business_id=v_biz;
  update public.mpesa_callback_queue set confirmed=true,updated_at=now()
    where id=v_fee.id and business_id=v_biz;

  insert into public.loans
    (business_id,branch_id,client_id,application_id,loan_officer_id,product_id,
     loan_no,principal_amount,disbursed_amount,interest_rate,interest_type,
     term_weeks,processing_fee,processing_fee_paid,registration_fee_due,
     registration_fee_paid,total_interest,total_payable,weekly_installment,
     total_paid,outstanding_balance,arrears_amount,overdue_days,
     disbursement_method,disbursement_date,first_repayment_date,maturity_date,
     status,loan_type,notes)
  values(v_biz,v_client.branch_id,v_client.id,v_app,v_staff,v_product.id,
    'LIL-20261202-02',5000,5000,5.8,'flat',4,500,500,0,0,
    1160,6160,1540,0,6160,0,0,'cash',date '2026-12-02',
    date '2026-12-03',date '2026-12-30','active','repeat_loan',
    'Owner-approved exception to Wima: KES 220 DAILY x 28; effective flat weekly rate 5.8%. Historical cash disbursement on 2 Dec 2026.')
  returning id into v_loan;
  update public.loan_applications set status='disbursed',updated_at=now()
    where id=v_app and business_id=v_biz;

  insert into public.loan_schedules
    (business_id,branch_id,loan_id,installment_no,due_date,principal_due,
     interest_due,total_due,principal_paid,interest_paid,total_paid,status)
  select v_biz,v_client.branch_id,v_loan,i,date '2026-12-02'+i,
    case when i<28 then 178.57 else 178.61 end,
    case when i<28 then 41.43 else 41.39 end,
    220,case when i=1 then 178.57 when i=2 then 64.94 else 0 end,
    case when i=1 then 41.43 when i=2 then 15.06 else 0 end,
    case when i=1 then 220 when i=2 then 80 else 0 end,
    case when i=1 then 'paid'
      when date '2026-12-02'+i < (now() at time zone 'Africa/Nairobi')::date then 'overdue'
      when i=2 then 'partial' else 'pending' end
  from generate_series(1,28) i;

  insert into public.loan_repayments
    (business_id,branch_id,loan_id,receipt_no,amount,payment_method,
     payment_reference,payment_date,sender_name,sender_phone,
     principal_portion,interest_portion,loan_portion,mpesa_confirmed,
     collected_by,notes,sms_balance_after)
  values(v_biz,v_client.branch_id,v_loan,v_payment.trans_id,300,'mpesa',
    v_payment.trans_id,v_payment.created_at,
    concat_ws(' ',v_payment.first_name,v_payment.middle_name,v_payment.last_name),
    v_payment.msisdn,243.51,56.49,300,true,v_staff,
    'Existing M-Pesa receipt ending T8EZ matched by owner confirmation; second-loan repayment',5860)
  returning id into v_repayment;
  update public.mpesa_callback_queue set confirmed=true,loan_id=v_loan,
    repayment_id=v_repayment,updated_at=now()
    where id=v_payment.id and business_id=v_biz;
  update public.mpesa_callback_queue set loan_id=v_loan,updated_at=now()
    where id=v_fee.id and business_id=v_biz;
  update public.unmatched_payments set resolved=true,resolved_at=now(),
    loan_id=v_loan,repayment_id=case when upper(mpesa_reference)=upper(v_payment.trans_id)
      then v_repayment else null end,
    notes=concat_ws(' | ',notes,'Lilian second-loan correction 2026-12-08')
    where business_id=v_biz and branch_id=v_client.branch_id and not resolved
      and upper(mpesa_reference) in (upper(v_fee.trans_id),upper(v_payment.trans_id));
  select coalesce(sum(s.total_due-s.total_paid),0),min(s.due_date)
    into v_due,v_oldest from public.loan_schedules s
    where s.business_id=v_biz and s.loan_id=v_loan
      and s.due_date<(now() at time zone 'Africa/Nairobi')::date
      and s.total_due>s.total_paid;
  update public.loans set total_paid=300,outstanding_balance=5860,
    arrears_amount=v_due,
    overdue_days=coalesce((now() at time zone 'Africa/Nairobi')::date-v_oldest,0),
    updated_at=now() where id=v_loan and business_id=v_biz;

  -- Newer installations already post some entries with loan/repayment
  -- triggers. Fill only missing entry keys and verify the complete journal.
  insert into public.nyilora_accounting_entries
    (business_id,branch_id,entry_date,account_code,account_name,account_type,
     debit,credit,description,source_table,source_id,entry_key,loan_id,created_by)
  values
    (v_biz,v_client.branch_id,date '2026-12-02','1100','Principal Receivable','asset',
      5000,0,'Lilian second loan, cash disbursed','loans',v_loan::text,'principal_receivable',v_loan,v_staff),
    (v_biz,v_client.branch_id,date '2026-12-02','1000','Cash','asset',
      0,5000,'Lilian second loan, cash disbursed','loans',v_loan::text,'cash_disbursed',v_loan,v_staff)
  on conflict (business_id,source_table,source_id,entry_key) do nothing;

  select count(*) into v_count from public.nyilora_accounting_entries e
    where e.business_id=v_biz and e.source_table='mpesa_callback_queue'
      and e.source_id=v_fee.id::text;
  if v_count not in (0,2) then raise exception 'KES 500 callback journal is incomplete'; end if;
  if v_count=2 and not (
    exists(select 1 from public.nyilora_accounting_entries e
      where e.business_id=v_biz and e.source_table='mpesa_callback_queue'
        and e.source_id=v_fee.id::text and e.account_code='1010' and e.debit=500)
    and exists(select 1 from public.nyilora_accounting_entries e
      where e.business_id=v_biz and e.source_table='mpesa_callback_queue'
        and e.source_id=v_fee.id::text and e.account_code='2200' and e.credit=500)) then
    raise exception 'KES 500 callback journal is unexpected';
  end if;
  v_cash_account:=case when v_count=2 then '2200' else '1010' end;
  v_cash_name:=case when v_count=2 then 'Suspense' else 'M-Pesa' end;
  insert into public.nyilora_accounting_entries
    (business_id,branch_id,entry_date,account_code,account_name,account_type,
     debit,credit,description,source_table,source_id,entry_key,loan_id,created_by)
  values
    (v_biz,v_client.branch_id,date '2026-12-02',v_cash_account,v_cash_name,
      case when v_count=2 then 'liability' else 'asset' end,
      500,0,'Existing M-Pesa processing fee matched',
      'nyilora_suspense_fee_allocations',v_allocation::text,'payment_applied',v_loan,v_staff),
    (v_biz,v_client.branch_id,date '2026-12-02','1150','Client Charges Receivable','asset',
      0,500,'Existing M-Pesa processing fee matched',
      'nyilora_suspense_fee_allocations',v_allocation::text,'fee_receivable_cleared',v_loan,v_staff)
  on conflict (business_id,source_table,source_id,entry_key) do nothing;

  select count(*) into v_count from public.nyilora_accounting_entries e
    where e.business_id=v_biz and e.source_table='mpesa_callback_queue'
      and e.source_id=v_payment.id::text;
  if v_count not in (0,2) then raise exception 'KES 300 callback journal is incomplete'; end if;
  if v_count=2 and not (
    exists(select 1 from public.nyilora_accounting_entries e
      where e.business_id=v_biz and e.source_table='mpesa_callback_queue'
        and e.source_id=v_payment.id::text and e.account_code='1010' and e.debit=300)
    and exists(select 1 from public.nyilora_accounting_entries e
      where e.business_id=v_biz and e.source_table='mpesa_callback_queue'
        and e.source_id=v_payment.id::text and e.account_code='2200' and e.credit=300)) then
    raise exception 'KES 300 callback journal is unexpected';
  end if;
  v_cash_account:=case when v_count=2 then '2200' else '1010' end;
  v_cash_name:=case when v_count=2 then 'Suspense' else 'M-Pesa' end;
  insert into public.nyilora_accounting_entries
    (business_id,branch_id,entry_date,account_code,account_name,account_type,
     debit,credit,description,source_table,source_id,entry_key,loan_id,created_by)
  values
    (v_biz,v_client.branch_id,date '2026-12-07',v_cash_account,v_cash_name,
      case when v_count=2 then 'liability' else 'asset' end,
      300,0,'Existing M-Pesa loan repayment',
      'loan_repayments',v_repayment::text,'receipt',v_loan,v_staff),
    (v_biz,v_client.branch_id,date '2026-12-07','1100','Principal Receivable','asset',
      0,243.51,'Existing M-Pesa loan repayment',
      'loan_repayments',v_repayment::text,'principal',v_loan,v_staff),
    (v_biz,v_client.branch_id,date '2026-12-07','4000','Interest Income','income',
      0,56.49,'Existing M-Pesa loan repayment',
      'loan_repayments',v_repayment::text,'interest',v_loan,v_staff)
  on conflict (business_id,source_table,source_id,entry_key) do nothing;
  if v_count=2 and exists(select 1 from public.nyilora_accounting_entries e
      where e.business_id=v_biz and e.source_table='loan_repayments'
        and e.source_id=v_repayment::text and e.entry_key='receipt'
        and e.account_code='1010' and e.debit=300)
    and not (
      exists(select 1 from public.nyilora_accounting_entries e
        where e.business_id=v_biz and e.source_table='loan_repayments'
          and e.source_id=v_repayment::text and e.entry_key='suspense_cleared'
          and e.account_code='2200' and e.debit=300)
      and exists(select 1 from public.nyilora_accounting_entries e
        where e.business_id=v_biz and e.source_table='loan_repayments'
          and e.source_id=v_repayment::text and e.entry_key='cash_reclassified'
          and e.account_code='1010' and e.credit=300)) then
    raise exception 'Repayment cash journal was posted without clearing its callback suspense';
  end if;

  -- The historical receipt is reconciled here; do not send an automatic
  -- backdated repayment SMS. Nyilora can send a current-balance message.
  update public.nyilora_sms_outbox set status='cancelled'
    where business_id=v_biz and repayment_id=v_repayment
      and status in ('queued','blocked_no_credit');
  insert into public.nyilora_domain_audit
    (business_id,branch_id,actor_staff_id,action,entity_type,entity_id,new_value)
  values(v_biz,v_client.branch_id,v_staff,'owner_confirmed_second_loan_reconciliation',
    'loans',v_loan::text,
    jsonb_build_object('principal',5000,'cash_disbursement_date','2026-12-02',
      'daily_due',220,'days',28,'total_payable',6160,'fee_queue_id',v_fee.id,
      'repayment_queue_id',v_payment.id,'loan_repayment',300,
      'outstanding_after_repayment',5860,'receipt_identity_confirmed_by_owner',true));

  if (select count(*) from public.loan_schedules s where s.loan_id=v_loan)<>28
    or (select sum(s.total_due) from public.loan_schedules s where s.loan_id=v_loan)<>6160
    or (select sum(s.total_paid) from public.loan_schedules s where s.loan_id=v_loan)<>300
    or (select sum(r.loan_portion) from public.loan_repayments r where r.loan_id=v_loan)<>300
    or not exists(select 1 from public.nyilora_charges c where c.id=v_charge
      and c.loan_id=v_loan and c.amount_paid=500 and c.status='paid')
    or not exists(select 1 from public.loans l where l.id=v_loan
      and l.total_paid=300 and l.outstanding_balance=5860)
    or not exists(select 1 from public.mpesa_callback_queue q where q.id=v_fee.id and q.confirmed)
    or not exists(select 1 from public.mpesa_callback_queue q where q.id=v_payment.id
      and q.confirmed and q.repayment_id=v_repayment)
    or (select coalesce(sum(e.debit-e.credit),0) from public.nyilora_accounting_entries e
      where e.business_id=v_biz and
        ((e.source_table='loans' and e.source_id=v_loan::text)
         or (e.source_table='nyilora_charges' and e.source_id=v_charge::text)
         or (e.source_table='nyilora_suspense_fee_allocations' and e.source_id=v_allocation::text)
         or (e.source_table='loan_repayments' and e.source_id=v_repayment::text)))<>0
    or not exists(select 1 from public.nyilora_accounting_entries e
      where e.business_id=v_biz and e.source_table='loans' and e.source_id=v_loan::text
        and e.entry_key='principal_receivable' and e.account_code='1100' and e.debit=5000)
    or not exists(select 1 from public.nyilora_accounting_entries e
      where e.business_id=v_biz and e.source_table='loans' and e.source_id=v_loan::text
        and e.entry_key='cash_disbursed' and e.account_code='1000' and e.credit=5000)
    or not exists(select 1 from public.nyilora_accounting_entries e
      where e.business_id=v_biz and e.source_table='loan_repayments'
        and e.source_id=v_repayment::text and e.entry_key='principal'
        and e.account_code='1100' and e.credit=243.51)
    or not exists(select 1 from public.nyilora_accounting_entries e
      where e.business_id=v_biz and e.source_table='loan_repayments'
        and e.source_id=v_repayment::text and e.entry_key='interest'
        and e.account_code='4000' and e.credit=56.49) then
    raise exception 'Second-loan reconciliation failed; all changes rolled back';
  end if;
end $$;
commit;

select l.loan_no,l.status,l.principal_amount,l.total_interest,l.total_payable,
  l.total_paid,l.outstanding_balance,l.weekly_installment,
  count(s.id) as daily_installments,sum(s.total_due) as schedule_due,
  sum(s.total_paid) as schedule_paid,
  max(c.amount_paid) as processing_fee_paid,
  (select count(*) from public.mpesa_callback_queue q where q.loan_id=l.id
     and q.confirmed) as linked_mpesa_receipts
from public.loans l
join public.loan_schedules s on s.loan_id=l.id and s.business_id=l.business_id
join public.nyilora_charges c on c.loan_id=l.id and c.business_id=l.business_id
  and c.charge_type='processing_fee'
where l.business_id='BIZ-A1C8E7FBD382' and l.loan_no='LIL-20261202-02'
group by l.id;
