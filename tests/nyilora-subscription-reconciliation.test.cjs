const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const { stripTypeScriptTypes } = require('node:module');

const projectUrl = 'https://sedzaagjqfsoxglcwyed.supabase.co';
const businessId = 'BIZ-A1C8E7FBD382';
const checkoutId = 'checkout-for-december-subscription';

async function runCase({ resultCode = 0, responseCode = '0', cycleBusiness = businessId } = {}) {
  let handler;
  const calls = { queries: [], updates: [] };
  const source = stripTypeScriptTypes(fs.readFileSync(
    'supabase/functions/reconcile-service-payment/index.ts', 'utf8'))
    .replace(/^import .*;\r?\n/gm, '');
  const admin = {
    auth: { getUser: async () => ({ data: { user: { id: 'admin-auth' } }, error: null }) },
    from(table) {
      const query = {
        select: () => query,
        eq: (_column, value) => {
          if (_column === 'business_id' && value !== businessId) query.mismatch = true;
          return query;
        },
        neq: () => query,
        update: value => { calls.updates.push({ table, value }); return query; },
        maybeSingle: async () => ({ data: table === 'loan_staff'
          ? { business_id: businessId, role: 'admin', is_active: true }
          : table === 'loan_billing_cycles' && !query.mismatch && cycleBusiness === businessId
            ? { id: 'cycle-id', business_id: cycleBusiness, billing_month: '2026-12-01',
              amount: 3000, status: 'initiated', checkout_request_id: checkoutId }
            : null, error: null }),
      };
      return query;
    },
  };
  vm.runInNewContext(source, {
    serve: fn => { handler = fn; }, createClient: () => admin,
    Deno: { env: { get: name => ({
      SUPABASE_URL: projectUrl, SUPABASE_SERVICE_ROLE_KEY: 'test-key',
      SERVICE_SHORTCODE: '600123', SERVICE_CONSUMER_KEY: 'owner-key',
      SERVICE_CONSUMER_SECRET: 'owner-secret', SERVICE_PASSKEY: 'owner-passkey',
      SERVICE_DARAJA_ENVIRONMENT: 'production',
    })[name] } },
    fetch: async (url, options) => {
      if (url.includes('/oauth/')) return new Response(JSON.stringify({ access_token: 'owner-token' }));
      calls.queries.push(JSON.parse(options.body));
      return new Response(JSON.stringify({ ResponseCode: responseCode, ResultCode: resultCode }));
    },
    Response, Request, URL, AbortSignal, Date, Intl, console, btoa,
  }, { filename: 'reconcile-service-payment/index.ts' });
  const response = await handler(new Request(`${projectUrl}/functions/v1/reconcile-service-payment`, {
    method: 'POST', headers: { authorization: 'Bearer admin-token' }, body: '{}',
  }));
  return { result: await response.json(), calls };
}

async function main() {
  const pending = await runCase({ resultCode: 1032 });
  assert.equal(pending.result.paid, false);
  assert.equal(pending.calls.updates.length, 0);

  const failedApi = await runCase({ responseCode: '1' });
  assert.equal(failedApi.result.ok, false);
  assert.equal(failedApi.calls.updates.length, 0);

  const otherBusiness = await runCase({ cycleBusiness: 'BIZ-OTHER' });
  assert.equal(otherBusiness.result.paid, false);
  assert.equal(otherBusiness.calls.queries.length, 0);

  const paid = await runCase();
  assert.equal(paid.result.paid, true);
  assert.equal(paid.calls.queries[0].CheckoutRequestID, checkoutId);
  assert.equal(paid.calls.updates[0].value.actual_amount, 3000);
  assert.equal(paid.calls.updates[0].value.receipt_number, undefined);
  console.log('PASS: subscription is paid only after Safaricom verifies the saved company checkout');
}

main().catch(error => { console.error(error); process.exitCode = 1; });
