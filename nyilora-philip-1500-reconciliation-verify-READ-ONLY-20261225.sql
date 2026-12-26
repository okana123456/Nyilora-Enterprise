-- READ ONLY. Run after recording the missing M-Pesa receipt in Nyilora.
-- Does not display the full receipt, national ID, phone, or SMS text.
with receipt as (
  select r.* from public.loan_repayments r
  where r.business_id='BIZ-A1C8E7FBD382'
    and upper(coalesce(r.payment_reference,''))='ULODD6V3UW'
), target_loan as (
  select l.* from public.loans l
  join public.loan_clients c on c.id=l.client_id and c.business_id=l.business_id
  where l.business_id='BIZ-A1C8E7FBD382' and l.loan_no='427950'
    and regexp_replace(coalesce(c.id_number,''),'[^0-9]','','g')='25245894'
)
select right('ULODD6V3UW',4) as receipt_last_four,
  (select count(*) from receipt) as repayment_rows,
  (select coalesce(sum(amount),0) from receipt) as recorded_kes,
  (select coalesce(sum(loan_portion),0) from receipt) as applied_to_loan_kes,
  (select count(*) from receipt r join target_loan l on l.id=r.loan_id) as linked_to_correct_loan,
  (select status from target_loan limit 1) as loan_status,
  (select total_paid from target_loan limit 1) as total_paid_kes,
  (select outstanding_balance from target_loan limit 1) as balance_kes,
  (select coalesce(sum(s.total_paid),0) from public.loan_schedules s
    join target_loan l on l.id=s.loan_id) as schedule_paid_kes,
  (select coalesce(sum(e.debit),0) from public.nyilora_accounting_entries e
    join receipt r on e.source_table='loan_repayments' and e.source_id=r.id::text
    where e.entry_key='receipt') as journal_receipt_debit_kes,
  (select coalesce(sum(e.credit),0) from public.nyilora_accounting_entries e
    join receipt r on e.source_table='loan_repayments' and e.source_id=r.id::text
    where e.entry_key in ('principal','interest')) as journal_loan_credit_kes,
  (select count(*) from public.mpesa_callback_queue q
    where upper(q.trans_id)='ULODD6V3UW' and not q.confirmed and not q.dismissed) as pending_callback_rows,
  (select coalesce(jsonb_agg(o.status), '[]'::jsonb)
    from public.nyilora_sms_outbox o join receipt r on r.id=o.repayment_id) as sms_statuses;
