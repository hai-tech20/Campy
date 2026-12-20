// Vercel Edge Function: serves the latest Campy APK from the project's own
// domain instead of redirecting visitors to GitHub.
//
// The APK is published to GitHub Releases by Codemagic. This route fetches it
// on demand and streams it back with `Content-Disposition: attachment`, so the
// in-app download button saves `campy.apk` straight to the visitor's device
// without ever showing a github.com URL.

export const config = {
  runtime: 'edge',
};

const APK_URL =
  'https://github.com/hai-tech20/Campy/releases/latest/download/campy.apk';

export default async function handler(request: Request) {
  try {
    const upstream = await fetch(APK_URL, {
      redirect: 'follow',
      headers: {
        // GitHub serves the asset from a CDN; a descriptive UA avoids any
        // generic bot throttling.
        'User-Agent': 'Campy-Download-Proxy (+https://campy.skybuildtechnologies.com)',
      },
    });

    if (!upstream.ok || upstream.body == null) {
      return new Response('The latest build is not available yet.', {
        status: 502,
        headers: { 'Content-Type': 'text/plain; charset=utf-8' },
      });
    }

    // Forward the APK bytes, but force a file download with a friendly name.
    const headers: Record<string, string> = {
      'Content-Type': 'application/vnd.android.package-archive',
      'Content-Disposition': 'attachment; filename="campy.apk"',
      'Cache-Control': 'no-cache, no-store, must-revalidate',
    };
    const contentLength = upstream.headers.get('content-length');
    if (contentLength != null) headers['Content-Length'] = contentLength;

    return new Response(upstream.body, {
      status: upstream.status,
      headers,
    });
  } catch {
    return new Response('Could not reach the build server. Please try again.', {
      status: 502,
      headers: { 'Content-Type': 'text/plain; charset=utf-8' },
    });
  }
}
