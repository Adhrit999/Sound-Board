// Creates a Razorpay order. Needs Vercel env vars: SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY,
// RAZORPAY_KEY_ID, RAZORPAY_KEY_SECRET. Returns 501 until they are all set.
export async function POST(request) {
  const e = process.env;
  if (!e.SUPABASE_URL || !e.SUPABASE_SERVICE_ROLE_KEY || !e.RAZORPAY_KEY_ID || !e.RAZORPAY_KEY_SECRET)
    return Response.json({ error: 'Payments are not set up yet.' }, { status: 501 });
  const db = { apikey: e.SUPABASE_SERVICE_ROLE_KEY, Authorization: `Bearer ${e.SUPABASE_SERVICE_ROLE_KEY}`, 'Content-Type': 'application/json' };
  // Only the signed-in owner of the booking may start a payment.
  const who = await fetch(`${e.SUPABASE_URL}/auth/v1/user`, { headers: { apikey: e.SUPABASE_SERVICE_ROLE_KEY, Authorization: request.headers.get('authorization') || '' } });
  if (!who.ok) return Response.json({ error: 'Please sign in.' }, { status: 401 });
  const user = await who.json();
  const { bookingId } = await request.json().catch(() => ({}));
  if (!/^[0-9a-f-]{36}$/i.test(bookingId || '')) return Response.json({ error: 'Bad booking.' }, { status: 400 });
  const rows = await (await fetch(`${e.SUPABASE_URL}/rest/v1/bookings?id=eq.${bookingId}&user_id=eq.${user.id}&select=price,status,payment_status,payment_order_id`, { headers: db })).json();
  const b = rows[0];
  if (!b || b.payment_status !== 'unpaid' || !['pending', 'confirmed'].includes(b.status))
    return Response.json({ error: 'This booking cannot be paid.' }, { status: 409 });
  // Reuse the first order, so a second attempt cannot orphan a payment made on it.
  if (b.payment_order_id) return Response.json({ keyId: e.RAZORPAY_KEY_ID, orderId: b.payment_order_id, amount: Math.round(Number(b.price) * 100) });
  const res = await fetch('https://api.razorpay.com/v1/orders', {
    method: 'POST',
    headers: { Authorization: 'Basic ' + Buffer.from(`${e.RAZORPAY_KEY_ID}:${e.RAZORPAY_KEY_SECRET}`).toString('base64'), 'Content-Type': 'application/json' },
    body: JSON.stringify({ amount: Math.round(Number(b.price) * 100), currency: 'INR', receipt: bookingId })
  });
  const order = await res.json();
  if (!res.ok) return Response.json({ error: 'Could not start the payment.' }, { status: 502 });
  const saved = await fetch(`${e.SUPABASE_URL}/rest/v1/bookings?id=eq.${bookingId}&payment_order_id=is.null`, { method: 'PATCH', headers: db, body: JSON.stringify({ payment_order_id: order.id }) });
  const rows2 = saved.ok ? await (await fetch(`${e.SUPABASE_URL}/rest/v1/bookings?id=eq.${bookingId}&select=payment_order_id`, { headers: db })).json() : [];
  if (!rows2[0]?.payment_order_id) return Response.json({ error: 'Could not start the payment.' }, { status: 502 });
  order.id = rows2[0].payment_order_id;
  return Response.json({ keyId: e.RAZORPAY_KEY_ID, orderId: order.id, amount: order.amount });
}
