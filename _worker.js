// Armedias — Cloudflare Pages gatekeeper. Only these public paths are served; everything else (source code, guide) is 404.
const MAP = {
  '/': '/domain-hosting/',
  '/app': '/domain-hosting/app/',
  '/app/': '/domain-hosting/app/',
  '/robots.txt': '/domain-hosting/robots.txt',
  '/favicon.ico': '/domain-hosting/logo.png',
  '/b': '/domain-hosting/b/',
  '/b/': '/domain-hosting/b/',
  '/admin': '/domain-hosting/admin/',
  '/admin/': '/domain-hosting/admin/',
  '/features': '/domain-hosting/features/',
  '/features/': '/domain-hosting/features/',
  '/pricing': '/domain-hosting/pricing/',
  '/pricing/': '/domain-hosting/pricing/',
  '/enterprise': '/domain-hosting/enterprise/',
  '/enterprise/': '/domain-hosting/enterprise/',
  '/crm-for-isp': '/domain-hosting/crm-for-isp/',
  '/crm-for-isp/': '/domain-hosting/crm-for-isp/',
  '/billing-software-for-shops': '/domain-hosting/billing-software-for-shops/',
  '/billing-software-for-shops/': '/domain-hosting/billing-software-for-shops/',
  '/crm-for-agencies': '/domain-hosting/crm-for-agencies/',
  '/crm-for-agencies/': '/domain-hosting/crm-for-agencies/',
  '/zoho-crm-alternative': '/domain-hosting/zoho-crm-alternative/',
  '/zoho-crm-alternative/': '/domain-hosting/zoho-crm-alternative/',
  '/isp-billing-software': '/domain-hosting/isp-billing-software/',
  '/isp-billing-software/': '/domain-hosting/isp-billing-software/',
  '/whatsapp-billing-software': '/domain-hosting/whatsapp-billing-software/',
  '/whatsapp-billing-software/': '/domain-hosting/whatsapp-billing-software/',
  '/gst-billing-software': '/domain-hosting/gst-billing-software/',
  '/gst-billing-software/': '/domain-hosting/gst-billing-software/',
  '/recovery-management-software': '/domain-hosting/recovery-management-software/',
  '/recovery-management-software/': '/domain-hosting/recovery-management-software/',
  '/lead-management-crm': '/domain-hosting/lead-management-crm/',
  '/lead-management-crm/': '/domain-hosting/lead-management-crm/',
  '/terms': '/domain-hosting/terms/',
  '/terms/': '/domain-hosting/terms/',
  '/privacy': '/domain-hosting/privacy/',
  '/privacy/': '/domain-hosting/privacy/',
  '/refund': '/domain-hosting/refund/',
  '/refund/': '/domain-hosting/refund/',
  '/site.css': '/domain-hosting/site.css',
  '/sitemap.xml': '/domain-hosting/sitemap.xml',
  '/config.js': '/domain-hosting/config.js',
  '/logo.png': '/domain-hosting/logo.png'
};

const json = (body, status = 200) => new Response(JSON.stringify(body), { status, headers:{ 'content-type':'application/json; charset=utf-8', 'cache-control':'no-store' } });
const sbFetch = (env, path, init = {}) => fetch(env.SUPABASE_URL + path, { ...init, headers:{ apikey:env.SUPABASE_SERVICE_ROLE_KEY, Authorization:'Bearer ' + env.SUPABASE_SERVICE_ROLE_KEY, ...(init.headers || {}) } });
const one = async (env, path) => { const r = await sbFetch(env, path); const d = await r.json(); return Array.isArray(d) ? d[0] : d; };

async function sendWhatsAppImage(request, env) {
  if (!env.SUPABASE_URL || !env.SUPABASE_SERVICE_ROLE_KEY) return json({ success:false, message:'WhatsApp delivery is not enabled on this CRM yet.' }, 503);
  const jwt = (request.headers.get('Authorization') || '').replace(/^Bearer\s+/i, '');
  if (!jwt) return json({ success:false, message:'Please sign in again.' }, 401);
  const ur = await fetch(env.SUPABASE_URL + '/auth/v1/user', { headers:{ apikey:env.SUPABASE_SERVICE_ROLE_KEY, Authorization:'Bearer ' + jwt } });
  if (!ur.ok) return json({ success:false, message:'Session expired.' }, 401);
  const user = await ur.json();
  const staff = await one(env, '/rest/v1/crm_users?select=tenant_id,role,status,is_deleted&auth_user_id=eq.' + encodeURIComponent(user.id) + '&limit=1');
  if (!staff || staff.is_deleted || staff.status !== 'Active' || !['super_admin','admin'].includes(staff.role)) return json({ success:false, message:'Only the owner or admin can send official WhatsApp messages.' }, 403);
  const form = await request.formData(), kind = String(form.get('kind') || ''), id = Number(form.get('id'));
  const image = form.get('image');
  if (!['inv','rcp'].includes(kind) || !Number.isInteger(id) || id < 1 || !(image instanceof File)) return json({ success:false, message:'Invalid bill or receipt.' }, 400);
  if (image.size > 8 * 1024 * 1024 || !String(image.type).startsWith('image/')) return json({ success:false, message:'Receipt image must be below 8 MB.' }, 400);
  const conn = await one(env, '/rest/v1/whatsapp_connections?select=*&tenant_id=eq.' + encodeURIComponent(staff.tenant_id) + '&limit=1');
  if (!conn || !conn.phone_id || !conn.access_token) return json({ success:false, message:'Connect WhatsApp Business API first.' }, 400);
  const table = kind === 'inv' ? 'invoices' : 'payments';
  const doc = await one(env, '/rest/v1/' + table + '?select=*&tenant_id=eq.' + encodeURIComponent(staff.tenant_id) + '&id=eq.' + id + '&is_deleted=eq.false&limit=1');
  if (!doc) return json({ success:false, message:'Document not found.' }, 404);
  const customer = await one(env, '/rest/v1/customers?select=full_name,phone&tenant_id=eq.' + encodeURIComponent(staff.tenant_id) + '&id=eq.' + doc.customer_id + '&limit=1');
  let to = String(customer?.phone || '').replace(/\D/g,''); if (to.length === 10) to = '91' + to; if (!to) return json({ success:false, message:'Customer has no valid WhatsApp number.' }, 400);
  const media = new FormData(); media.set('messaging_product','whatsapp'); media.set('file', image, kind === 'inv' ? 'invoice.png' : 'receipt.png'); media.set('type', image.type || 'image/png');
  const base = 'https://graph.facebook.com/v21.0/' + conn.phone_id;
  const up = await fetch(base + '/media', { method:'POST', headers:{ Authorization:'Bearer ' + conn.access_token }, body:media });
  const upData = await up.json(); if (!up.ok) return json({ success:false, message:(upData.error && upData.error.message) || 'Meta could not upload the receipt image.' }, 502);
  const number = kind === 'inv' ? doc.invoice_number : doc.receipt_number;
  const amount = 'INR ' + Number(kind === 'inv' ? doc.total : doc.amount || 0).toLocaleString('en-IN');
  const payload = { messaging_product:'whatsapp', to, type:'template', template:{ name:kind === 'inv' ? conn.invoice_template : conn.receipt_template, language:{ code:conn.lang || 'en' }, components:[
    { type:'header', parameters:[{ type:'image', image:{ id:upData.id } }] },
    { type:'body', parameters:[{ type:'text',text:String(customer.full_name || 'Customer').slice(0,120) },{ type:'text',text:String(number || '').slice(0,120) },{ type:'text',text:amount }] }
  ] } };
  const sent = await fetch(base + '/messages', { method:'POST', headers:{ Authorization:'Bearer ' + conn.access_token,'content-type':'application/json' }, body:JSON.stringify(payload) });
  const sentData = await sent.json(); if (!sent.ok) return json({ success:false, message:(sentData.error && (sentData.error.error_user_msg || sentData.error.message)) || 'Meta rejected the template message.' }, 502);
  return json({ success:true, message:'Image sent through WhatsApp Business.', message_id:sentData.messages?.[0]?.id || '' });
}
export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname === '/api/whatsapp/send') {
      if (request.method !== 'POST') return json({ success:false, message:'Method not allowed' }, 405);
      return sendWhatsAppImage(request, env);
    }
    const target = MAP[url.pathname];
    if (!target) return new Response('Not found', { status: 404, headers: { 'content-type': 'text/plain' } });
    const res = await env.ASSETS.fetch(new Request(new URL(target, url.origin), { method: 'GET', headers: request.headers }));
    const h = new Headers(res.headers);
    h.set('X-Content-Type-Options', 'nosniff');
    h.set('Referrer-Policy', 'strict-origin-when-cross-origin');
    if (url.pathname.startsWith('/admin') || url.pathname.startsWith('/app') || url.pathname.startsWith('/b')) h.set('X-Robots-Tag', 'noindex, nofollow');
    if (url.pathname === '/config.js') h.set('Cache-Control', 'no-cache');
    return new Response(res.body, { status: res.status, headers: h });
  }
};
