// Vercel Edge Function: server-rendered Open Graph tags for shared Campy links.
//
// Campy's web build is a single-page Flutter bundle, so every URL used to
// return the same static meta tags and WhatsApp/Telegram/Facebook previews all
// showed the Campy logo. When a listing (or profile) link is opened by a link
// crawler, this function looks the item up in Supabase and returns a tiny HTML
// document whose Open Graph tags point at the real product photo, title and
// price. Human visitors are bounced straight into the app.

export const config = {
  runtime: 'edge',
};

const SUPABASE_URL = 'https://kjgkvhvbabzgdladsqci.supabase.co';
// The publishable (anon) key is public by design — it is embedded in every web
// build and only grants whatever RLS allows. It can be overridden per deploy.
const SUPABASE_KEY =
  process.env.SUPABASE_PUBLISHABLE_KEY ??
  'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.' +
    'eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImtqZ2t2aHZiYWJ6Z2RsYWRzcWNpIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTcxODYxNTUsImV4cCI6MjExMjc2MjE1NX0.' +
    'eQ0605_W0RUHWpfZ69_ozrIlzDEUmdgFm8Ggi7j-5Es';

const SITE = 'https://campy.skybuildtechnologies.com';
const STORAGE_BUCKET = 'campy-images';
const FALLBACK_IMAGE = `${SITE}/icons/Icon-512.png`;

const CRAWLER_IMAGE_PLACEHOLDER = FALLBACK_IMAGE;

interface OgData {
  title: string;
  description: string;
  image: string;
  url: string;
}

function escapeHtml(value: string): string {
  return value
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function storageUrl(path: string): string {
  return `${SUPABASE_URL}/storage/v1/object/public/${STORAGE_BUCKET}/${path}`;
}

function formatUgx(value: number): string {
  return value.toString().replace(/\B(?=(\d{3})+(?!\d))/g, ',');
}

async function sb(path: string): Promise<any> {
  const response = await fetch(`${SUPABASE_URL}/rest/v1/${path}`, {
    headers: {
      apikey: SUPABASE_KEY,
      Authorization: `Bearer ${SUPABASE_KEY}`,
      Accept: 'application/json',
    },
  });
  if (!response.ok) return null;
  return response.json();
}

async function listingOg(id: string): Promise<OgData | null> {
  const rows = await sb(
    `listings?id=eq.${encodeURIComponent(id)}` +
      '&select=title,price,is_free,is_rent,pickup_location,description,seller_id,' +
      'listing_photos(storage_path,sort_order)&limit=1',
  );
  const listing = Array.isArray(rows) ? rows[0] : null;
  if (!listing) return null;

  const photos = Array.isArray(listing.listing_photos)
    ? [...listing.listing_photos].sort(
        (a: any, b: any) => (a.sort_order ?? 0) - (b.sort_order ?? 0),
      )
    : [];
  const firstPath = photos.find((p: any) => p?.storage_path)?.storage_path;
  const image = firstPath ? storageUrl(firstPath) : CRAWLER_IMAGE_PLACEHOLDER;

  let sellerName = 'Campus member';
  if (listing.seller_id) {
    const profiles = await sb(
      `public_profiles?id=eq.${encodeURIComponent(listing.seller_id)}` +
        '&select=name&limit=1',
    );
    sellerName = profiles?.[0]?.name ?? sellerName;
  }

  const priceLabel =
    listing.is_free || (!listing.is_rent && Number(listing.price) === 0)
      ? 'Free'
      : listing.is_rent
        ? `For rent · UGX ${formatUgx(Number(listing.price) || 0)}`
        : `UGX ${formatUgx(Number(listing.price) || 0)}`;

  const title = `${listing.title} — ${priceLabel}`;
  const location = listing.pickup_location || 'campus pickup';
  const base =
    `${listing.title} · ${priceLabel} from ${sellerName} at ${location}. `;
  const description = listing.description
    ? `${base}${listing.description}`.slice(0, 200)
    : `${base}Find it on Campy.`;

  return {
    title,
    description,
    image,
    url: `${SITE}/?listing=${encodeURIComponent(id)}`,
  };
}

async function profileOg(id: string): Promise<OgData | null> {
  const profiles = await sb(
    `public_profiles?id=eq.${encodeURIComponent(id)}&select=name&limit=1`,
  );
  const name = profiles?.[0]?.name;
  if (!name) return null;

  const listings = await sb(
    `listings?seller_id=eq.${encodeURIComponent(id)}` +
      '&status=eq.active&select=listing_photos(storage_path,sort_order)' +
      '&order=created_at.desc&limit=1',
  );
  const photos = Array.isArray(listings?.[0]?.listing_photos)
    ? listings[0].listing_photos
    : [];
  const firstPath = photos.find((p: any) => p?.storage_path)?.storage_path;
  const image = firstPath ? storageUrl(firstPath) : CRAWLER_IMAGE_PLACEHOLDER;

  return {
    title: `${name} on Campy`,
    description: `See what ${name} is selling on Campy — the campus marketplace for university students.`,
    image,
    url: `${SITE}/?u=${encodeURIComponent(id)}`,
  };
}

function renderHtml(data: OgData): string {
  const title = escapeHtml(data.title);
  const description = escapeHtml(data.description);
  const image = escapeHtml(data.image);
  const url = escapeHtml(data.url);
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${title}</title>
<meta name="description" content="${description}">
<link rel="canonical" href="${url}">
<meta property="og:type" content="product">
<meta property="og:site_name" content="Campy">
<meta property="og:title" content="${title}">
<meta property="og:description" content="${description}">
<meta property="og:url" content="${url}">
<meta property="og:image" content="${image}">
<meta property="og:image:secure_url" content="${image}">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:title" content="${title}">
<meta name="twitter:description" content="${description}">
<meta name="twitter:image" content="${image}">
<meta name="theme-color" content="#F36B21">
<script>location.replace(${JSON.stringify(data.url)});</script>
</head>
<body>
<p>Opening Campy… <a href="${url}">${title}</a></p>
</body>
</html>`;
}

export default async function handler(request: Request) {
  const { searchParams } = new URL(request.url);
  const listingId = searchParams.get('listing');
  const profileId = searchParams.get('u');

  let data: OgData | null = null;
  try {
    if (listingId) {
      data = await listingOg(listingId);
    } else if (profileId) {
      data = await profileOg(profileId);
    }
  } catch {
    data = null;
  }

  if (!data) {
    return new Response(null, {
      status: 302,
      headers: { Location: SITE },
    });
  }

  return new Response(renderHtml(data), {
    status: 200,
    headers: {
      'Content-Type': 'text/html; charset=utf-8',
      'Cache-Control': 'public, max-age=300, s-maxage=600',
    },
  });
}
