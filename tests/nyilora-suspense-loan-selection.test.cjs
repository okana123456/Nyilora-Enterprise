const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const html = fs.readFileSync('index.html', 'utf8');
const start = html.indexOf('function suspenseLoanOption(');
const end = html.indexOf('function filterSuspenseLoans(', start);
assert(start > 0 && end > start, 'Suspense loan selection functions exist');

const selection = {
  options: [],
  value: '',
  set innerHTML(markup) {
    this.options = [...markup.matchAll(/<option value="([^"]+)"([^>]*)>/g)]
      .map((match) => ({ value: match[1], selected: /\bselected\b/.test(match[2]) }));
    this.value = this.options.find((option) => option.selected)?.value || '';
  },
  set selectedIndex(index) {
    this.value = index < 0 ? '' : this.options[index]?.value || '';
  },
};
const search = { dataset: { amount: '3320' } };
let previewCount = 0;
const context = {
  document: { getElementById: (id) => ({ suspMatchLoan: selection, suspMatchSearch: search })[id] },
  escapeHtml: (value) => String(value).replaceAll('&', '&amp;').replaceAll('<', '&lt;'),
  fmtMoney: (value) => Number(value).toFixed(2),
  previewSuspenseMatch: (amount) => { assert.equal(amount, 3320); previewCount++; },
};
vm.createContext(context);
vm.runInContext(html.slice(start, end), context);

const carolyne = { id: 'loan-1', loan_no: '123456', outstanding_balance: 4000,
  loan_clients: { full_name: 'Carolyne Ngeso', phone: '', id_number: '' } };
const other = { id: 'loan-2', loan_no: '654321', outstanding_balance: 2000,
  loan_clients: { full_name: 'Another Client', phone: '', id_number: '' } };

context.renderSuspenseLoanOptions([carolyne]);
assert.equal(selection.value, 'loan-1', 'one search result is selected automatically');
context.renderSuspenseLoanOptions([carolyne, other]);
assert.equal(selection.value, '', 'ambiguous results require an explicit selection');
context.renderSuspenseLoanOptions([carolyne, other], 'loan-2');
assert.equal(selection.value, 'loan-2', 'a prior valid selection is preserved');
context.renderSuspenseLoanOptions([]);
assert.equal(selection.value, '', 'an empty result cannot leave a stale loan selected');
assert.equal(previewCount, 4);
console.log('PASS: Suspense loan selection handles one, multiple and no matches');
