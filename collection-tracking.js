// Read-only client counts for the officer collection reports.
(function(root){
  const cents=value=>Math.round(Math.max(0,Number(value)||0)*100);
  const validDate=value=>/^\d{4}-\d{2}-\d{2}$/.test(String(value||''));
  function progress(reporting,loans,schedules,repayments,dueDate,beforeDate,throughDate,dateOf,officerOf){
    if(!validDate(dueDate)||!validDate(beforeDate)||!validDate(throughDate))return [];
    const loanById=new Map(loans.map(loan=>[loan.id,loan]));
    const due=[...new Map(schedules.filter(schedule=>schedule.due_date===dueDate&&loanById.has(schedule.loan_id))
      .map(schedule=>[schedule.id,schedule])).values()];
    if(!due.length)return [];
    const dueLoanIds=new Set(due.map(schedule=>schedule.loan_id));
    const dueLoans=loans.filter(loan=>dueLoanIds.has(loan.id));
    const dueReps=repayments.filter(repayment=>dueLoanIds.has(repayment.loan_id));
    const before=reporting.allocatedSchedules(dueLoans,schedules.filter(schedule=>dueLoanIds.has(schedule.loan_id)),dueReps,beforeDate,dateOf);
    const through=throughDate===beforeDate?before:
      reporting.allocatedSchedules(dueLoans,schedules.filter(schedule=>dueLoanIds.has(schedule.loan_id)),dueReps,throughDate,dateOf);
    const beforeById=new Map(before.schedules.map(schedule=>[schedule.id,schedule]));
    const throughById=new Map(through.schedules.map(schedule=>[schedule.id,schedule]));
    const grouped=new Map();
    for(const schedule of due){
      const loan=loanById.get(schedule.loan_id);
      const officerId=officerOf(loan.loan_officer_id);
      const clientId=loan.client_id||`loan:${loan.id}`;
      const key=`${loan.branch_id||''}|${officerId||''}|${clientId}`;
      if(!grouped.has(key))grouped.set(key,{
        branchId:loan.branch_id||null,officerId:officerId||null,clientId,
        dueCents:0,beforeCents:0,throughCents:0
      });
      const row=grouped.get(key);
      const total=cents(schedule.total_due);
      row.dueCents+=total;
      row.beforeCents+=Math.min(total,cents(beforeById.get(schedule.id)?.total_paid));
      row.throughCents+=Math.min(total,cents(throughById.get(schedule.id)?.total_paid));
    }
    return [...grouped.values()].filter(row=>row.dueCents>0).map(row=>({
      ...row,
      clearedBefore:row.beforeCents>=row.dueCents,
      clearedThrough:row.throughCents>=row.dueCents,
    }));
  }
  function summary(rows,phase='through'){
    const due=rows.length;
    const prepaid=rows.filter(row=>row.clearedBefore).length;
    const cleared=rows.filter(row=>phase==='before'?row.clearedBefore:row.clearedThrough).length;
    return {due,target:Math.floor(due*0.95),prepaid,cleared,clearedOnDay:Math.max(0,cleared-prepaid),
      remaining:due-cleared,rate:due?cleared/due*100:0};
  }
  let dashboard=null,selectedDate=null,exportRows={daily:[],prepayment:[]};
  const safe=value=>String(value??'').replace(/[&<>"']/g,char=>({
    '&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'
  })[char]);
  function reportRows(rows,phase){
    const staff=new Map(dashboard.officers.map(officer=>[officer.id,officer]));
    const groups=new Map();
    for(const row of rows){
      if(!staff.has(row.officerId))continue;
      const key=`${row.branchId||''}|${row.officerId}`;
      if(!groups.has(key))groups.set(key,{branchId:row.branchId,officer:staff.get(row.officerId),clients:[]});
      groups.get(key).clients.push(row);
    }
    const byBranch=new Map();
    for(const group of groups.values()){
      const branch=group.branchId||'';
      if(!byBranch.has(branch))byBranch.set(branch,[]);
      byBranch.get(branch).push(group);
    }
    const display=[],download=[];
    const all=[];
    for(const [branchId,officerGroups] of [...byBranch].sort((a,b)=>dashboard.branchName(a[0]).localeCompare(dashboard.branchName(b[0])))){
      const branchClients=officerGroups.flatMap(group=>group.clients);
      all.push(...branchClients);
      const branchLabel=dashboard.branchName(branchId);
      const add=(label,kind,clients)=>{
        const count=summary(clients,phase);
        const record={label,branch:branchLabel,kind,...count};
        display.push(record);
        download.push({
          'Branch / Officer':label,'Branch':branchLabel,'Clients Due':count.due,
          '95% Target':count.target,'Prepaid':count.prepaid,'Cleared':count.cleared,
          'Cleared on Due Day':count.clearedOnDay,'Still Due':count.remaining,
          'Collection Rate %':count.rate/100,
        });
      };
      add(branchLabel,'branch',branchClients);
      for(const group of officerGroups.sort((a,b)=>String(a.officer.name||'').localeCompare(String(b.officer.name||'')))){
        add(group.officer.name||group.officer.email||'Officer','officer',group.clients);
      }
    }
    if(byBranch.size>1){
      const count=summary(all,phase);
      display.push({label:'ALL BRANCHES',branch:'',kind:'total',...count});
      download.push({'Branch / Officer':'ALL BRANCHES','Branch':'','Clients Due':count.due,
        '95% Target':count.target,'Prepaid':count.prepaid,'Cleared':count.cleared,
        'Cleared on Due Day':count.clearedOnDay,'Still Due':count.remaining,
        'Collection Rate %':count.rate/100});
    }
    return {display,download};
  }
  function renderTable(title,dueDate,rows,kind){
    const phase=kind==='prepayment'?'before':'through';
    const report=reportRows(rows,phase);
    exportRows[kind]=report.download.map(row=>({'Due Date':dueDate,...row}));
    const cell=row=>`<tr${row.kind==='branch'||row.kind==='total'?' style="font-weight:700;background:rgba(255,255,255,0.05)"':''}>
      <td>${safe(row.label)}</td><td>${safe(row.branch)}</td><td>${row.due}</td>
      <td>${row.target}</td><td>${row.prepaid}</td><td>${row.cleared}</td>
      <td>${row.remaining}</td><td><strong style="color:${row.rate>=95?'var(--accent-green)':'var(--accent-red)'}">${row.rate.toFixed(1)}%</strong></td></tr>`;
    return `<div class="card" style="margin:18px 0">
      <h3 style="margin-bottom:6px">${safe(title)} · ${safe(dueDate)}</h3>
      <p style="font-size:12px;color:var(--text-secondary);margin-bottom:12px">95% target = whole-number part of 95% of clients due. ${kind==='prepayment'?'Prepaid means fully cleared before the due day.':'Cleared includes prepayments and payments received on the due day.'}</p>
      <div class="table-wrap"><table><thead><tr><th>Branch / Officer</th><th>Branch</th><th>Clients Due</th><th>95% Target</th><th>Prepaid</th><th>Cleared</th><th>Still Due</th><th>CR</th></tr></thead>
      <tbody>${report.display.map(cell).join('')||'<tr><td colspan="8" style="text-align:center">No scheduled client dues for this date and portfolio</td></tr>'}</tbody></table></div>
    </div>`;
  }
  function configure(options){
    dashboard=options;
    if(!selectedDate||selectedDate>options.today)selectedDate=options.today;
  }
  function render(date=selectedDate){
    const panel=typeof document==='undefined'?null:document.getElementById('collectionTrackingPanel');
    if(!panel||!dashboard)return;
    if(!validDate(date)||date>dashboard.today)date=dashboard.today;
    selectedDate=date;
    const tomorrow=dashboard.shiftDate(date,1);
    const visible=new Set(dashboard.officers.map(officer=>officer.id));
    const args=[dashboard.reporting,dashboard.loans,dashboard.schedules,dashboard.repayments];
    const daily=progress(...args,date,dashboard.shiftDate(date,-1),date,dashboard.dateOf,dashboard.officerOf)
      .filter(row=>visible.has(row.officerId));
    const prepayment=progress(...args,tomorrow,date,date,dashboard.dateOf,dashboard.officerOf)
      .filter(row=>visible.has(row.officerId));
    panel.innerHTML=`<div class="card" style="margin:12px 0 18px">
      <div style="display:flex;align-items:end;gap:10px;flex-wrap:wrap;justify-content:space-between">
        <div><h2 style="margin-bottom:5px">Collection Rate Tracking</h2>
          <p style="font-size:12px;color:var(--text-secondary)">Each client is cleared when all loan installments due on that date are fully paid. Registration, processing, penalties and excess are excluded.</p></div>
        <label style="font-size:12px">Collection date <input class="input" type="date" value="${safe(date)}" max="${safe(dashboard.today)}" onchange="CollectionTracking.render(this.value)"></label>
      </div>
      <div style="display:flex;gap:8px;flex-wrap:wrap;margin-top:12px">
        <button class="btn btn-outline btn-sm" onclick="CollectionTracking.download('daily')">⬇ Download daily Excel</button>
        <button class="btn btn-outline btn-sm" onclick="CollectionTracking.download('prepayment')">⬇ Download prepayment Excel</button>
      </div>
      <p style="font-size:11px;color:var(--text-secondary);margin-top:8px">Use Refresh above to include new payments. Past dates use the current loan schedule if a loan was later restructured.</p>
    </div>
    ${renderTable('Daily collection rate',date,daily,'daily')}
    ${renderTable('Prepayment rate for next-day dues',tomorrow,prepayment,'prepayment')}`;
  }
  function download(kind){
    if(!dashboard||!['daily','prepayment'].includes(kind)||typeof XLSX==='undefined')return;
    const dueDate=kind==='daily'?selectedDate:dashboard.shiftDate(selectedDate,1);
    const sheet=XLSX.utils.json_to_sheet(exportRows[kind]);
    for(let index=0;index<exportRows[kind].length;index++){
      const rateCell=sheet[`J${index+2}`];
      if(rateCell)rateCell.z='0.0%';
    }
    sheet['!cols']=[{wch:13},{wch:26},{wch:20},{wch:14},{wch:12},{wch:12},{wch:12},{wch:20},{wch:12},{wch:18}];
    const book=XLSX.utils.book_new();
    XLSX.utils.book_append_sheet(book,sheet,kind==='daily'?'Daily CR':'Prepayment CR');
    XLSX.writeFile(book,`${dashboard.brand}_${kind}_CR_${dueDate}.xlsx`);
  }
  const api={progress,summary,configure,render,download};
  if(typeof module!=='undefined')module.exports=api;
  root.CollectionTracking=api;
})(typeof globalThis!=='undefined'?globalThis:this);
