// Vercel Edge Function: dynamic sitemap for Campy.
// Lists public feature routes plus live active listings, events and wants/gigs
// so search engines discover real campus content automatically.

export const config = {
  runtime: 'edge',
};

const SUPABASE_URL = 'https://kjgkvhvbabzgdladsqci.supabase.co';
const SUPABASE_KEY =
  process.env.SUPABASE_PUBLISHABLE_KEY ??
  'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.' +
    'eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImtqZ2t2aHZiYWJ6Z2RsYWRzcWNpIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTcxODYxNTUsImV4cCI6MjExMjc2MjE1NX0.' +
    'eQ0605_W0RUHWpfZ69_ozrIlzDEUmdgFm8Ggi7j-5Es';

const SITE = 'https://campy.skybuildtechnologies.com';

interface SitemapEntry {
  loc: string;
  lastmod?: string;
  changefreq: string;
  priority: string;
}

function escapeXml(value: string): string {
  return value
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');
}

function toIsoDate(value: unknown): string | undefined {
  if (typeof value !== 'string' || !value) return undefined;
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return undefined;
  return date.toISOString().slice(0, 10);
}

async function sbList(path: string): Promise<Array<Record<string, unknown>>> {
  try {
    const response = await fetch(`${SUPABASE_URL}/rest/v1/${path}`, {
      headers: {
        apikey: SUPABASE_KEY,
        Authorization: `Bearer ${SUPABASE_KEY}`,
        Accept: 'application/json',
      },
    });
    if (!response.ok) return [];
    const data = await response.json();
    return Array.isArray(data) ? data : [];
  } catch {
    return [];
  }
}

export default async function handler() {
  const today = new Date().toISOString().slice(0, 10);
  const entries: SitemapEntry[] = [
    { loc: `${SITE}/`, lastmod: today, changefreq: 'daily', priority: '1.0' },
    { loc: `${SITE}/marketplace`, lastmod: today, changefreq: 'daily', priority: '0.95' },
    { loc: `${SITE}/events`, lastmod: today, changefreq: 'daily', priority: '0.9' },
    { loc: `${SITE}/wants`, lastmod: today, changefreq: 'daily', priority: '0.85' },
    { loc: `${SITE}/gigs`, lastmod: today, changefreq: 'daily', priority: '0.85' },
    { loc: `${SITE}/download`, lastmod: today, changefreq: 'monthly', priority: '0.8' },
    { loc: `${SITE}/privacy`, lastmod: today, changefreq: 'yearly', priority: '0.3' },
    { loc: `${SITE}/terms`, lastmod: today, changefreq: 'yearly', priority: '0.3' },
  ];

  const [listings, events, wanted] = await Promise.all([
    sbList('listings?status=eq.active&select=id,created_at&order=created_at.desc&limit=200'),
    sbList('events?status=eq.active&select=id,updated_at,created_at&order=starts_at.desc&limit=100'),
    sbList('wanted_posts?status=eq.open&select=id,created_at&order=created_at.desc&limit=100'),
  ]);

  for (const row of listings) {
    if (typeof row.id === 'string' && row.id) {
      entries.push({
        loc: `${SITE}/p/${encodeURIComponent(row.id)}`,
        lastmod: toIsoDate(row.created_at),
        changefreq: 'weekly',
        priority: '0.7',
      });
    }
  }
  for (const row of events) {
    if (typeof row.id === 'string' && row.id) {
      entries.push({
        loc: `${SITE}/event/${encodeURIComponent(row.id)}`,
        lastmod: toIsoDate(row.updated_at ?? row.created_at),
        changefreq: 'daily',
        priority: '0.8',
      });
    }
  }
  for (const row of wanted) {
    if (typeof row.id === 'string' && row.id) {
      entries.push({
        loc: `${SITE}/wanted/${encodeURIComponent(row.id)}`,
        lastmod: toIsoDate(row.created_at),
        changefreq: 'weekly',
        priority: '0.6',
      });
    }
  }

  const xml = [
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">',
    ...entries.map(
      (e) =>
        `  <url>\n` +
        `    <loc>${escapeXml(e.loc)}</loc>\n` +
        (e.lastmod ? `    <lastmod>${e.lastmod}</lastmod>\n` : '') +
        `    <changefreq>${e.changefreq}</changefreq>\n` +
        `    <priority>${e.priority}</priority>\n` +
        `  </url>`,
    ),
    '</urlset>',
  ].join('\n');

  return new Response(xml, {
    status: 200,
    headers: {
      'Content-Type': 'application/xml; charset=utf-8',
      'Cache-Control': 'public, max-age=1800, s-maxage=3600',
    },
  });
}
