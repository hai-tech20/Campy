// Vercel Edge Function: server-rendered Open Graph & SEO tags for Campy URLs.
//
// Campy's web build is a single-page Flutter bundle. When a listing, event,
// profile, or public feature route is opened by a link crawler (WhatsApp,
// Telegram, Facebook, Twitter, Googlebot, etc.), this function returns a tiny
// HTML document with unique title, description, canonical URL, and the real
// product photo or event banner image. Human visitors are bounced into the app.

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

interface OgData {
  title: string;
  description: string;
  image: string;
  url: string;
  type?: 'website' | 'product';
  body?: string;
}

const STATIC_ROUTES: Record<string, OgData> = {
  marketplace: {
    title: 'Campy Marketplace — Buy, Sell & Rent on Campus',
    description:
      'Browse textbooks, electronics, fashion, food, rentals, tutoring and verified campus vendor shops at your university in Uganda.',
    image: FALLBACK_IMAGE,
    url: `${SITE}/marketplace`,
    type: 'website',
    body: 'Browse textbooks, tech, hostel essentials, food, rentals, and tutoring from students and verified campus vendors on Campy.',
  },
  wants: {
    title: 'Campus Wants — Request Items & Services on Campy',
    description:
      'Post what you need on campus and connect with students or vendors who can help, fast and safely inside your university.',
    image: FALLBACK_IMAGE,
    url: `${SITE}/wants`,
    type: 'website',
    body: 'Looking for a textbook, charger, ride, or service? Post a Want on Campy and let your campus community respond.',
  },
  gigs: {
    title: 'Campus Gigs — Student Jobs & Side Hustles on Campy',
    description:
      'Discover student gigs, tutoring, deliveries, design work and campus opportunities. Apply directly on Campy.',
    image: FALLBACK_IMAGE,
    url: `${SITE}/gigs`,
    type: 'website',
    body: 'Find flexible campus gigs and student jobs or post a gig to hire verified students at your university.',
  },
  events: {
    title: 'Campus Events & Tickets — Campy',
    description:
      'Explore upcoming university parties, concerts, road trips, conferences and festivals. Buy QR-verified tickets securely on Campy.',
    image: FALLBACK_IMAGE,
    url: `${SITE}/events`,
    type: 'website',
    body: 'Discover upcoming campus events and buy digital QR tickets with MTN Mobile Money, Airtel Money, or your Campy wallet.',
  },
  download: {
    title: 'Download Campy — Android App & iPhone Web App',
    description:
      'Get Campy on Android (.apk) or install the full-screen Campy Web App on iPhone (iOS) with offline caching and automatic updates.',
    image: FALLBACK_IMAGE,
    url: `${SITE}/download`,
    type: 'website',
    body: 'Download Campy for Android or install the Campy Web App on iOS directly from Safari with Add to Home Screen.',
  },
  privacy: {
    title: 'Privacy Policy — Campy',
    description:
      'Read how Campy by SkyBuild Technologies collects, uses and protects your personal information and payment data.',
    image: FALLBACK_IMAGE,
    url: `${SITE}/privacy`,
    type: 'website',
    body: 'Privacy Policy for Campy — campus marketplace operated by SkyBuild Technologies in Kampala, Uganda.',
  },
  terms: {
    title: 'Terms of Service — Campy',
    description:
      'Read the Terms of Service for buying, selling, renting, events, tickets, and wallet payments on Campy.',
    image: FALLBACK_IMAGE,
    url: `${SITE}/terms`,
    type: 'website',
    body: 'Terms of Service for Campy — campus marketplace operated by SkyBuild Technologies in Kampala, Uganda.',
  },
};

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

function formatEventDateShort(iso: string | null | undefined): string {
  if (!iso) return '';
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return '';
  return date.toLocaleString('en-UG', {
    timeZone: 'Africa/Kampala',
    day: 'numeric',
    month: 'short',
    year: 'numeric',
    hour: 'numeric',
    minute: '2-digit',
  });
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
  const image = firstPath ? storageUrl(firstPath) : FALLBACK_IMAGE;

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
    url: `${SITE}/p/${encodeURIComponent(id)}`,
    type: 'product',
    body: description,
  };
}

async function eventOg(id: string): Promise<OgData | null> {
  const rows = await sb(
    `events?id=eq.${encodeURIComponent(id)}` +
      '&select=title,description,event_type,location,pickup_location,starts_at,' +
      'poster_path,ticket_price_ugx,early_bird_price_ugx,early_bird_until,' +
      'couples_price_ugx,host_id&limit=1',
  );
  const event = Array.isArray(rows) ? rows[0] : null;
  if (!event) return null;

  const image = event.poster_path
    ? storageUrl(String(event.poster_path))
    : FALLBACK_IMAGE;

  const priceNum = Number(event.ticket_price_ugx) || 0;
  const priceLabel = priceNum > 0 ? `UGX ${formatUgx(priceNum)}` : 'Free entry';
  const when = formatEventDateShort(event.starts_at);
  const where = event.location || event.pickup_location || '';
  const summaryParts = [
    when,
    where,
    `Tickets from ${priceLabel}`,
  ].filter(Boolean);
  const title = `${event.title} — Tickets (${priceLabel})`;
  const description = [
    summaryParts.join(' · '),
    event.description ? String(event.description) : 'Buy your QR ticket on Campy.',
  ]
    .join('. ')
    .slice(0, 200);

  return {
    title,
    description,
    image,
    url: `${SITE}/event/${encodeURIComponent(id)}`,
    type: 'website',
    body: description,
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
  const image = firstPath ? storageUrl(firstPath) : FALLBACK_IMAGE;

  return {
    title: `${name} on Campy`,
    description: `See what ${name} is selling on Campy — the campus marketplace for university students.`,
    image,
    url: `${SITE}/u/${encodeURIComponent(id)}`,
    type: 'website',
    body: `Browse listings and campus store items from ${name} on Campy.`,
  };
}

function renderHtml(data: OgData): string {
  const title = escapeHtml(data.title);
  const description = escapeHtml(data.description);
  const image = escapeHtml(data.image);
  const url = escapeHtml(data.url);
  const ogType = data.type ?? 'website';
  const bodyText = escapeHtml(data.body ?? data.description);
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${title}</title>
<meta name="description" content="${description}">
<meta name="robots" content="index, follow, max-image-preview:large">
<link rel="canonical" href="${url}">
<meta property="og:type" content="${ogType}">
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
<h1>${title}</h1>
<p>${bodyText}</p>
<p><a href="${url}">Open on Campy</a></p>
</body>
</html>`;
}

export default async function handler(request: Request) {
  const { searchParams } = new URL(request.url);
  const listingId = searchParams.get('listing');
  const eventId = searchParams.get('event');
  const profileId = searchParams.get('u');
  const pageKey = searchParams.get('page')?.toLowerCase();

  let data: OgData | null = null;
  try {
    if (listingId) {
      data = await listingOg(listingId);
    } else if (eventId) {
      data = await eventOg(eventId);
    } else if (profileId) {
      data = await profileOg(profileId);
    } else if (pageKey && STATIC_ROUTES[pageKey]) {
      data = STATIC_ROUTES[pageKey];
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
