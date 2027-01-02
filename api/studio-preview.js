// Link preview for /s/<slug>: crawlers read the tags, people are sent on to the app.
module.exports = async (req, res) => {
  const slug = String(req.query.slug || '').toLowerCase().replace(/[^a-z0-9-]/g, '').slice(0, 120);
  const url = process.env.VITE_SUPABASE_URL, key = process.env.VITE_SUPABASE_ANON_KEY;
  const esc = v => String(v || '').replace(/[&<>"']/g, c => '&#' + c.charCodeAt(0) + ';');
  let s = null;
  try {
    const r = await fetch(url + '/rest/v1/studios?status=eq.published&select=title,description,price_per_hour,cover_photo_url&slug=eq.' + slug, { headers: { apikey: key, Authorization: 'Bearer ' + key } });
    s = (await r.json())[0];
  } catch (e) { /* fall back to the plain app */ }
  const title = s ? s.title + ' · ₹' + Number(s.price_per_hour) + '/hr' : 'Sound Board';
  const text = (s && s.description) || 'Book a music studio in Bengaluru.';
  const img = (s && s.cover_photo_url) || 'https://' + req.headers.host + '/icon-512.png';
  const go = s ? '/?studio=' + slug : '/';
  res.setHeader('Content-Type', 'text/html; charset=utf-8');
  res.setHeader('Cache-Control', 's-maxage=300');
  res.end('<!doctype html><meta charset="utf-8"><title>' + esc(title) + '</title><meta property="og:title" content="' + esc(title) + '"><meta property="og:description" content="' + esc(text.slice(0, 180)) + '"><meta property="og:image" content="' + esc(img) + '"><meta name="twitter:card" content="summary_large_image"><meta http-equiv="refresh" content="0;url=' + go + '"><a href="' + go + '">Open Sound Board</a>');
};
