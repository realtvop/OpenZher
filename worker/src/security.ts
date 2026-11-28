const encoder = new TextEncoder();

type WorkerSubtleCrypto = SubtleCrypto & {
  timingSafeEqual(left: ArrayBuffer, right: ArrayBuffer): boolean;
};

export async function isAuthorized(request: Request, secret: string | undefined): Promise<boolean> {
  const url = new URL(request.url);
  const loopback = url.hostname === 'localhost' || url.hostname === '127.0.0.1';
  if (url.protocol !== 'https:' && !loopback) return false;

  const expected = secret?.trim();
  if (!expected || expected.length < 32) return false;

  const provided = /^Bearer ([^\s,]+)$/i.exec(request.headers.get('Authorization') ?? '')?.[1];
  if (!provided) return false;

  const subtle = crypto.subtle as WorkerSubtleCrypto;
  const [providedHash, expectedHash] = await Promise.all([
    subtle.digest('SHA-256', encoder.encode(provided)),
    subtle.digest('SHA-256', encoder.encode(expected)),
  ]);
  return subtle.timingSafeEqual(providedHash, expectedHash);
}

export function respond(status: number, body: object | null = null, version?: number): Response {
  const headers = new Headers({
    'Cache-Control': 'no-store, no-cache, must-revalidate',
    Pragma: 'no-cache',
    'X-Content-Type-Options': 'nosniff',
    'Referrer-Policy': 'no-referrer',
  });
  if (version !== undefined) headers.set('ETag', `"${version}"`);
  if (body !== null) headers.set('Content-Type', 'application/json; charset=UTF-8');
  return new Response(body === null ? null : JSON.stringify(body), {
    status,
    statusText: status === 404 ? 'Not Found' : undefined,
    headers,
  });
}
