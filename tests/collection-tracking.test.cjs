const assert=require('node:assert/strict');
const Reporting=require('../nyilora-reporting.js');
const Tracking=require('../collection-tracking.js');

const loans=[
  {id:'l1',client_id:'c1',branch_id:'b1',loan_officer_id:'o1',total_payable:200,total_paid:200},
  {id:'l2',client_id:'c2',branch_id:'b1',loan_officer_id:'o1',total_payable:100,total_paid:100},
  {id:'l3',client_id:'c3',branch_id:'b1',loan_officer_id:'o2',total_payable:100,total_paid:50},
  {id:'l4',client_id:'c4',branch_id:'b2',loan_officer_id:'o3',total_payable:100,total_paid:100},
];
const schedules=[
  {id:'s1',loan_id:'l1',due_date:'2026-12-05',total_due:100,total_paid:100},
  {id:'s2',loan_id:'l1',due_date:'2026-12-12',total_due:100,total_paid:100},
  {id:'s3',loan_id:'l2',due_date:'2026-12-05',total_due:100,total_paid:100},
  {id:'s4',loan_id:'l3',due_date:'2026-12-05',total_due:100,total_paid:50},
  {id:'s5',loan_id:'l4',due_date:'2026-12-05',total_due:100,total_paid:100},
];
const repayments=[
  {id:'r1',loan_id:'l1',payment_date:'2026-12-04',amount:700,loan_portion:100,processing_fee_portion:500,registration_fee_portion:100},
  {id:'r2',loan_id:'l1',payment_date:'2026-12-05',amount:100,loan_portion:100},
  {id:'r3',loan_id:'l2',payment_date:'2026-12-05',amount:100,loan_portion:100},
  {id:'r4',loan_id:'l3',payment_date:'2026-12-05',amount:50,loan_portion:50},
  {id:'r5',loan_id:'l4',payment_date:'2026-12-06',amount:100,loan_portion:100},
];
const snapshot=JSON.stringify({loans,schedules,repayments});
const dateOf=repayment=>repayment.payment_date;
const rows=Tracking.progress(Reporting,loans,schedules,repayments,'2026-12-05','2026-12-04','2026-12-05',dateOf,id=>id);
assert.equal(rows.length,4);
assert.deepEqual(Tracking.summary(rows,'before'),{
  due:4,target:3,prepaid:1,cleared:1,clearedOnDay:0,remaining:3,rate:25,
});
assert.deepEqual(Tracking.summary(rows),{
  due:4,target:3,prepaid:1,cleared:2,clearedOnDay:1,remaining:2,rate:50,
});
assert.equal(Tracking.summary(rows.slice(0,3)).target,2,'95% of 3 uses its whole-number part');
assert.equal(Tracking.summary(Array(8).fill(rows[0])).target,7,'95% of 8 uses its whole-number part');
assert.equal(rows.find(row=>row.clientId==='c4').clearedThrough,false,'tomorrow payment cannot clear today');
assert.equal(rows.find(row=>row.clientId==='c1').clearedBefore,true,'fees do not count as loan payments');
assert.equal(JSON.stringify({loans,schedules,repayments}),snapshot,'reports never change financial records');
const panel={innerHTML:''};
global.document={getElementById:id=>id==='collectionTrackingPanel'?panel:null};
let fileName='',downloadedSheet;
global.XLSX={utils:{json_to_sheet:rows=>{downloadedSheet={J2:{v:rows[0]['Collection Rate %']}};return downloadedSheet;},book_new:()=>({}),book_append_sheet:()=>{}},
  writeFile:(_book,name)=>{fileName=name;}};
Tracking.configure({reporting:Reporting,loans,schedules,repayments,
  officers:[{id:'o1',name:'Officer One'},{id:'o2',name:'Officer Two'},{id:'o3',name:'Officer Three'}],
  dateOf,officerOf:id=>id,branchName:id=>id==='b1'?'Branch One':'Branch Two',
  shiftDate:(date,days)=>new Date(Date.parse(date+'T00:00:00Z')+days*86400000).toISOString().slice(0,10),
  today:'2026-12-05',brand:'TestBusiness'});
Tracking.render('2026-12-05');
assert.ok(panel.innerHTML.includes('Daily collection rate'));
assert.ok(panel.innerHTML.includes('Prepayment rate for next-day dues'));
assert.ok(panel.innerHTML.includes('Officer One'));
assert.ok(panel.innerHTML.includes('50.0%'));
Tracking.download('daily');
assert.equal(fileName,'TestBusiness_daily_CR_2026-12-05.xlsx');
assert.equal(downloadedSheet.J2.z,'0.0%');
assert.ok(Math.abs(downloadedSheet.J2.v-2/3)<1e-10);
delete global.document;delete global.XLSX;
console.log('PASS: officer collection counts, 95% rounding, prepayments, partial dues and future-payment cutoff');

