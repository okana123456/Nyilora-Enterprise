const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');

const html=fs.readFileSync(require('node:path').join(__dirname,'../index.html'),'utf8');
const start=html.indexOf('async function searchSuspenseFeeClients(');
const end=html.indexOf('\nasync function loadSuspenseFeeCharges(',start);
assert.ok(start>0&&end>start);

const select={innerHTML:'',value:''};
const message={textContent:''};
let found=[];
let loaded=[];
const query={
  select(){return this;},eq(){return this;},or(){return this;},order(){return this;},
  async limit(){return {data:found,error:null};}
};
const state={clientId:'old-client',charges:[{id:'old-fee'}]};
const context=vm.createContext({
  suspenseFeeSearchSequence:0,suspenseFeeState:state,
  document:{getElementById:id=>({suspFeeClient:select,suspFeeCharges:message})[id]},
  sb:()=>query,currentUser:{business_id:'BIZ-A1C8E7FBD382'},
  escapeHtml:value=>String(value),previewSuspenseFeeMatch(){},
  async loadSuspenseFeeCharges(id){loaded.push(id);state.clientId=id;},
  toast(){throw new Error('Unexpected search failure');}
});
vm.runInContext(html.slice(start,end),context);

(async()=>{
  found=[{id:'lillian',full_name:'Lillian Akinyi Onyango',phone:'',id_number:''}];
  await context.searchSuspenseFeeClients('Lillian');
  assert.equal(select.value,'lillian');
  assert.deepEqual(loaded,['lillian'],'a single beneficiary should load open fees without another tap');
  found=[{id:'one',full_name:'First',phone:'',id_number:''},{id:'two',full_name:'Second',phone:'',id_number:''}];
  await context.searchSuspenseFeeClients('Akinyi');
  assert.equal(state.clientId,null,'a new search must clear the previous beneficiary');
  assert.equal(state.charges.length,0,'a new search must clear previous fee choices');
  assert.deepEqual(loaded,['lillian'],'ambiguous beneficiaries require a deliberate choice');
  console.log('PASS: Fee matching loads one beneficiary and clears stale selections.');
})().catch(error=>{console.error(error);process.exitCode=1;});
