-- NYILORA ENTERPRISE ONLY. Correct Milka Auma loan 329770.
-- First KES 138 cash receipt is genuine. Second, five minutes later, is a duplicate entry.
-- KES 137.50 settles the rolled penalty in the loan balance; KES 0.50 remains client credit.
-- Sent SMS records are retained as historical communications; the duplicate is detached.
-- Run the ENTIRE script in Nyilora's Supabase SQL Editor. Any failed guard rolls back all changes.
BEGIN;
DO $$
DECLARE
  v_business constant text := 'BIZ-A1C8E7FBD382';
  v_loan public.loans%ROWTYPE;
  v_keep public.loan_repayments%ROWTYPE;
  v_duplicate public.loan_repayments%ROWTYPE;
  v_schedule public.loan_schedules%ROWTYPE;
  v_charge public.nyilora_charges%ROWTYPE;
  v_penalty public.loan_penalties%ROWTYPE;
  v_rows integer;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('nyilora-milka-329770-duplicate-20261223'));
  SELECT * INTO v_loan FROM public.loans
    WHERE business_id=v_business AND id='ea6cc4df-8b2d-4d2f-aea0-689510597f63'::uuid FOR UPDATE;
  SELECT * INTO v_keep FROM public.loan_repayments
    WHERE business_id=v_business AND id='46d3068b-07a7-4800-882e-5967b141fcbd'::uuid FOR UPDATE;
  SELECT * INTO v_duplicate FROM public.loan_repayments
    WHERE business_id=v_business AND id='10d9e7c1-de28-463e-80a5-3b724bde0d14'::uuid FOR UPDATE;
  SELECT * INTO v_schedule FROM public.loan_schedules
    WHERE business_id=v_business AND id='5cb0360f-1259-49b2-9bdc-9dcb73213ae3'::uuid FOR UPDATE;
  SELECT * INTO v_charge FROM public.nyilora_charges
    WHERE business_id=v_business AND id='001c05da-a081-4037-adec-732e34832aaa'::uuid FOR UPDATE;
  SELECT * INTO v_penalty FROM public.loan_penalties
    WHERE business_id=v_business AND id='81d6813c-9c84-405f-ae5f-7102f57aea95'::uuid FOR UPDATE;

  IF v_loan.id IS NULL OR v_keep.id IS NULL OR v_duplicate.id IS NULL
    OR v_schedule.id IS NULL OR v_charge.id IS NULL OR v_penalty.id IS NULL
    OR v_loan.loan_no<>'329770' OR v_loan.status<>'active'
    OR v_loan.total_payable<>5387.50 OR v_loan.total_paid<>5250
    OR v_loan.outstanding_balance<>137.50 OR v_loan.arrears_amount<>137.50
    OR v_keep.loan_id<>v_loan.id OR v_duplicate.loan_id<>v_loan.id
    OR v_keep.amount<>138 OR v_duplicate.amount<>138
    OR lower(v_keep.payment_method)<>'cash' OR lower(v_duplicate.payment_method)<>'cash'
    OR v_keep.loan_portion<>0 OR v_duplicate.loan_portion<>0
    OR v_keep.penalty_portion<>138 OR v_duplicate.penalty_portion<>138
    OR v_keep.credit_portion<>0 OR v_duplicate.credit_portion<>0
    OR v_keep.created_at>=v_duplicate.created_at
    OR v_schedule.loan_id<>v_loan.id OR v_schedule.installment_no<>8
    OR v_schedule.total_due<>962.50 OR v_schedule.total_paid<>825
    OR v_schedule.status<>'partial'
    OR v_charge.loan_id<>v_loan.id OR v_charge.charge_type<>'penalty'
    OR v_charge.amount<>137.50 OR v_charge.amount_paid<>0
    OR v_charge.status<>'waived' OR v_charge.source<>'system'
    OR v_penalty.loan_id<>v_loan.id OR v_penalty.penalty_amount<>137.50
    OR v_penalty.is_waived THEN
    RAISE EXCEPTION 'Milka loan, cash entries, schedule or penalty changed; nothing corrected';
  END IF;
  IF (SELECT coalesce(sum(r.loan_portion),0) FROM public.loan_repayments r
        WHERE r.business_id=v_business AND r.loan_id=v_loan.id)<>5250
    OR (SELECT coalesce(sum(s.total_paid),0) FROM public.loan_schedules s
        WHERE s.business_id=v_business AND s.loan_id=v_loan.id)<>5250
    OR (SELECT count(*) FROM public.mpesa_callback_queue q
        WHERE q.business_id=v_business AND q.repayment_id IN (v_keep.id,v_duplicate.id))<>0
    OR (SELECT count(*) FROM public.nyilora_excess_ledger e
        WHERE e.business_id=v_business AND e.repayment_id IN (v_keep.id,v_duplicate.id))<>0
    OR (SELECT count(*) FROM public.nyilora_sms_outbox m
        WHERE m.business_id=v_business AND m.repayment_id IN (v_keep.id,v_duplicate.id)
          AND m.status<>'sent')<>0
    OR (SELECT count(*) FROM public.nyilora_sms_outbox m
        WHERE m.business_id=v_business AND m.repayment_id IN (v_keep.id,v_duplicate.id))<>2
    OR (SELECT count(*) FROM public.nyilora_accounting_entries e
        WHERE e.business_id=v_business AND e.source_table='loan_repayments'
          AND e.source_id IN (v_keep.id::text,v_duplicate.id::text))<>4
    OR (SELECT count(*) FROM public.nyilora_accounting_entries e
        WHERE e.business_id=v_business AND e.source_table='nyilora_charges'
          AND e.source_id=v_charge.id::text)<>4 THEN
    RAISE EXCEPTION 'Milka repayment links or accounting changed; nothing corrected';
  END IF;
  IF (SELECT count(*) FROM public.nyilora_accounting_entries e
      WHERE e.business_id=v_business AND e.source_table='loan_repayments'
        AND e.source_id IN (v_keep.id::text,v_duplicate.id::text)
        AND ((e.entry_key='receipt' AND e.account_code='1000' AND e.debit=138 AND e.credit=0)
          OR (e.entry_key='penalty' AND e.account_code='4010' AND e.debit=0 AND e.credit=138)))<>4
    OR (SELECT count(*) FROM public.nyilora_accounting_entries e
      WHERE e.business_id=v_business AND e.source_table='nyilora_charges'
        AND e.source_id=v_charge.id::text
        AND ((e.entry_key='charge_receivable' AND e.account_code='1150' AND e.debit=137.50 AND e.credit=0)
          OR (e.entry_key='charge_income' AND e.account_code='4010' AND e.debit=0 AND e.credit=137.50)
          OR (e.entry_key='waiver_receivable_reversal' AND e.account_code='1150' AND e.debit=0 AND e.credit=137.50)
          OR (e.entry_key='waiver_income_reversal' AND e.account_code='4010' AND e.debit=137.50 AND e.credit=0)))<>4 THEN
    RAISE EXCEPTION 'Expected penalty accounting lines differ; nothing corrected';
  END IF;

  -- Keep the first sent SMS and the later sent SMS as history. Only its repayment link is detached.
  UPDATE public.nyilora_sms_outbox SET repayment_id=NULL
   WHERE business_id=v_business AND repayment_id=v_duplicate.id AND status='sent';
  GET DIAGNOSTICS v_rows=ROW_COUNT;
  IF v_rows<>1 THEN RAISE EXCEPTION 'Duplicate SMS could not be preserved'; END IF;
  DELETE FROM public.nyilora_accounting_entries
   WHERE business_id=v_business AND source_table='loan_repayments'
     AND source_id=v_duplicate.id::text;
  GET DIAGNOSTICS v_rows=ROW_COUNT;
  IF v_rows<>2 THEN RAISE EXCEPTION 'Duplicate accounting could not be removed'; END IF;
  DELETE FROM public.loan_repayments WHERE id=v_duplicate.id AND business_id=v_business;
  GET DIAGNOSTICS v_rows=ROW_COUNT;
  IF v_rows<>1 THEN RAISE EXCEPTION 'Duplicate cash entry could not be removed'; END IF;

  -- The first KES 138 receipt clears the KES 137.50 rolled balance. The extra 50 cents stays available.
  UPDATE public.loan_repayments
     SET loan_portion=137.50, penalty_portion=0, credit_portion=0.50,
         notes=coalesce(notes,'')||' [CORRECTION: KES 137.50 rolled balance cleared; KES 0.50 client credit. Duplicate cash entry removed.]',
         updated_at=now()
   WHERE id=v_keep.id AND business_id=v_business;
  UPDATE public.nyilora_accounting_entries
     SET account_code='1150',account_name='Client Charges Receivable',
         account_type='asset',credit=137.50,entry_key='rolled_penalty_receivable',
         description='Rolled penalty balance settled by cash receipt'
   WHERE business_id=v_business AND source_table='loan_repayments'
     AND source_id=v_keep.id::text AND entry_key='penalty';
  GET DIAGNOSTICS v_rows=ROW_COUNT;
  IF v_rows<>1 THEN RAISE EXCEPTION 'Original cash allocation could not be reclassified'; END IF;
  INSERT INTO public.nyilora_accounting_entries
    (business_id,branch_id,entry_date,account_code,account_name,account_type,
     debit,credit,description,source_table,source_id,entry_key,loan_id)
  VALUES (v_business,v_loan.branch_id,(v_keep.payment_date AT TIME ZONE 'Africa/Nairobi')::date,
    '2100','Client Credit','liability',0,0.50,'Excess from rolled penalty cash receipt',
    'loan_repayments',v_keep.id::text,'client_credit',v_loan.id);
  INSERT INTO public.nyilora_excess_ledger
    (business_id,branch_id,client_id,loan_id,repayment_id,amount_original,
     amount_available,status,source,notes)
  VALUES (v_business,v_loan.branch_id,v_loan.client_id,v_loan.id,v_keep.id,
    0.50,0.50,'available','manual_payment','KES 0.50 excess from KES 138 cash penalty settlement');

  -- Restore the waived accrual, then record its actual settlement without earning it twice.
  INSERT INTO public.nyilora_accounting_entries
    (business_id,branch_id,entry_date,account_code,account_name,account_type,
     debit,credit,description,source_table,source_id,entry_key,loan_id)
  VALUES
    (v_business,v_loan.branch_id,(v_keep.payment_date AT TIME ZONE 'Africa/Nairobi')::date,
     '1150','Client Charges Receivable','asset',137.50,0,
     'Reverse earlier waiver after actual penalty payment',
     'nyilora_charges',v_charge.id::text,'waiver_cancel_receivable',v_loan.id),
    (v_business,v_loan.branch_id,(v_keep.payment_date AT TIME ZONE 'Africa/Nairobi')::date,
     '4010','Penalty Income','income',0,137.50,
     'Reverse earlier waiver after actual penalty payment',
     'nyilora_charges',v_charge.id::text,'waiver_cancel_income',v_loan.id);
  UPDATE public.nyilora_charges
     SET amount_paid=137.50,status='paid',settled_at=now(),
         settlement_note='KES 137.50 settled by first cash receipt; prior waiver reversed',
         updated_at=now()
   WHERE id=v_charge.id AND business_id=v_business;

  UPDATE public.loan_schedules SET total_paid=962.50,status='paid',updated_at=now()
   WHERE id=v_schedule.id AND business_id=v_business;
  UPDATE public.loans
     SET total_paid=5387.50,outstanding_balance=0,arrears_amount=0,
         overdue_days=0,status='completed',updated_at=now()
   WHERE id=v_loan.id AND business_id=v_business;
  INSERT INTO public.nyilora_domain_audit
    (business_id,branch_id,action,entity_type,entity_id,old_value,new_value)
  VALUES (v_business,v_loan.branch_id,'duplicate_penalty_cash_correction',
    'loans',v_loan.id::text,
    jsonb_build_object('loan_no',v_loan.loan_no,'old_balance',v_loan.outstanding_balance,
      'duplicate_repayment_id',v_duplicate.id,'kept_repayment_id',v_keep.id,
      'charge_status',v_charge.status),
    jsonb_build_object('status','completed','balance',0,'penalty_paid',137.50,
      'client_credit',0.50,'duplicate_removed',true));

  IF (SELECT count(*) FROM public.loan_repayments r
      WHERE r.business_id=v_business AND r.id=v_duplicate.id)<>0
    OR (SELECT coalesce(sum(r.loan_portion),0) FROM public.loan_repayments r
      WHERE r.business_id=v_business AND r.loan_id=v_loan.id)<>5387.50
    OR (SELECT coalesce(sum(s.total_paid),0) FROM public.loan_schedules s
      WHERE s.business_id=v_business AND s.loan_id=v_loan.id)<>5387.50
    OR (SELECT l.outstanding_balance FROM public.loans l WHERE l.id=v_loan.id)<>0
    OR (SELECT sum(e.debit-e.credit) FROM public.nyilora_accounting_entries e
      WHERE e.business_id=v_business AND e.source_table='loan_repayments'
        AND e.source_id=v_keep.id::text)<>0 THEN
    RAISE EXCEPTION 'Post-correction reconciliation failed; all changes rolled back';
  END IF;
END $$;
COMMIT;

SELECT l.loan_no,l.status,l.total_payable,l.total_paid,l.outstanding_balance,
       l.arrears_amount,
       (SELECT coalesce(sum(r.loan_portion),0) FROM public.loan_repayments r WHERE r.loan_id=l.id) AS loan_repayments,
       (SELECT coalesce(sum(s.total_paid),0) FROM public.loan_schedules s WHERE s.loan_id=l.id) AS installments_paid,
       (SELECT count(*) FROM public.loan_repayments r WHERE r.loan_id=l.id AND r.amount=138) AS cash_138_entries,
       (SELECT coalesce(sum(e.amount_available),0) FROM public.nyilora_excess_ledger e
         WHERE e.loan_id=l.id AND e.status='available') AS available_credit
FROM public.loans l
WHERE l.business_id='BIZ-A1C8E7FBD382' AND l.loan_no='329770';
