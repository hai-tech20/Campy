// Vercel Edge Function: serves the version manifest used by the in-app update
// checker. Proxying it through the project domain keeps every build-related
// request off github.com.

export const config = {
  runtime: 'edge',
};

const VERSION_URL =
  'https://github.com/hai-tech20/Campy/releases/latest/download/version.json';

export default async function handler() {
  const headers = {
    'Content-Type': 'application/json',
    'Cache-Control': 'no-cache, no-store, must-revalidate',
    'Access-Control-Allow-Origin': '*',
  };
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 4000);
  try {
    const upstream = await fetch(VERSION_URL, {
      redirect: 'follow',
      signal: controller.signal,
    });

    if (!upstream.ok || upstream.body == null) {
      return new Response(
        JSON.stringify({ error: 'The latest version is unavailable.' }),
        { status: 502, headers },
      );
    }

    return new Response(upstream.body, {
      status: 200,
      headers,
    });
  } catch {
    return new Response(
      JSON.stringify({ error: 'Could not reach the version service.' }),
      { status: 502, headers },
    );
  } finally {
    clearTimeout(timeout);
  }
}
