// Razorpay webhook (event: payment.captured). Needs RAZORPAY_WEBHOOK_SECRET, SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY.
import { createHmac, timingSafeEqual } from 'node:crypto';
export async function POST(request) {
  const e = process.env;
  if (!e.RAZORPAY_WEBHOOK_SECRET || !e.SUPABASE_URL || !e.SUPABASE_SERVICE_ROLE_KEY) return new Response('not set up', { status: 501 });
  const raw = await request.text();
  const expected = Buffer.from(createHmac('sha256', e.RAZORPAY_WEBHOOK_SECRET).update(raw).digest('hex'));
  const given = Buffer.from(request.headers.get('x-razorpay-signature') || '');
  if (given.length !== expected.length || !timingSafeEqual(given, expected)) return new Response('bad signature', { status: 401 });
  const event = JSON.parse(raw);
  const p = event.payload?.payment?.entity;
  if (event.event !== 'payment.captured' || !p?.order_id || p.status !== 'captured' || p.currency !== 'INR' || !Number.isInteger(p.amount)) return new Response('ignored');
  const res = await fetch(`${e.SUPABASE_URL}/rest/v1/bookings?payment_order_id=eq.${encodeURIComponent(p.order_id)}&payment_status=eq.unpaid&price=eq.${Number(p.amount) / 100}`, {
    method: 'PATCH',
    headers: { apikey: e.SUPABASE_SERVICE_ROLE_KEY, Authorization: `Bearer ${e.SUPABASE_SERVICE_ROLE_KEY}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ payment_status: 'paid', payment_id: p.id, paid_at: new Date().toISOString() })
  });
  return new Response(res.ok ? 'ok' : 'retry', { status: res.ok ? 200 : 500 });
}
