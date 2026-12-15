// Vercel Edge Function: serves the version manifest used by the in-app update
// checker. Proxying it through the project domain keeps every build-related
// request off github.com.

export const config = {
  runtime: 'edge',
};

const VERSION_URL =
  'https://github.com/hai-tech20/Campy/releases/latest/download/version.json';

export default async function handler() {
  try {
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), 4000);
    const upstream = await fetch(VERSION_URL, {
      redirect: 'follow',
      signal: controller.signal,
    });
    clearTimeout(timeout);

    if (!upstream.ok) {
      return new Response('{}', {
        status: 200,
        headers: {
          'Content-Type': 'application/json',
          'Cache-Control': 'no-cache',
        },
      });
    }

    return new Response(upstream.body, {
      status: 200,
      headers: {
        'Content-Type': 'application/json',
        'Cache-Control': 'no-cache',
        'Access-Control-Allow-Origin': '*',
      },
    });
  } catch {
    return new Response('{}', {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    });
  }
}
