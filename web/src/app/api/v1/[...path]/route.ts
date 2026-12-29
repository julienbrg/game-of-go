import type { NextRequest } from 'next/server'

const TIMEOUT_MS = 30_000
const LOCAL_HOSTNAMES = ['localhost', '127.0.0.1', '[::1]']

function apiError(status: number, code: string, message: string) {
  return Response.json({ error: { code, message } }, { status })
}

// This route acts with the player's token, so any site able to call it could play for them.
// The host check stops DNS rebinding, the other two stop cross-site requests.
function isFromThisApp(request: NextRequest) {
  const host = request.headers.get('host') ?? ''
  if (!LOCAL_HOSTNAMES.includes(host.replace(/:\d+$/, ''))) return false

  const site = request.headers.get('sec-fetch-site')
  if (site && site !== 'same-origin' && site !== 'none') return false

  const origin = request.headers.get('origin')
  return !origin || origin === `http://${host}`
}

async function forward(request: NextRequest) {
  if (!isFromThisApp(request)) {
    return apiError(403, 'ForbiddenOrigin', 'Only this app can call the server')
  }

  const { pathname, search } = request.nextUrl
  const url = new URL(
    pathname.replace(/^\/api/, '') + search,
    process.env.SERVER_URL || 'http://127.0.0.1:3000'
  )

  const headers = new Headers()
  const contentType = request.headers.get('content-type')
  if (contentType) headers.set('content-type', contentType)
  if (process.env.PLAYER_TOKEN) headers.set('authorization', `Bearer ${process.env.PLAYER_TOKEN}`)

  const body = request.method === 'GET' ? undefined : await request.arrayBuffer()

  try {
    const response = await fetch(url, {
      method: request.method,
      headers,
      body,
      cache: 'no-store',
      redirect: 'error',
      signal: AbortSignal.timeout(TIMEOUT_MS),
    })
    return new Response(await response.arrayBuffer(), {
      status: response.status,
      headers: {
        'content-type': response.headers.get('content-type') ?? 'application/octet-stream',
        'cache-control': 'no-store',
      },
    })
  } catch {
    return apiError(502, 'ServerUnavailable', 'The server is unreachable')
  }
}

export { forward as GET, forward as POST }
