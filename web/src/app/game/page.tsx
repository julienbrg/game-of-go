import type { Metadata } from 'next'
import { notFound } from 'next/navigation'
import { GamePage } from '@/components/game/GamePage'
import { baseUrl } from '@/utils/baseUrl'

type Props = { searchParams: Promise<{ id?: string | string[]; address?: string | string[] }> }

const matching = (value: string | string[] | undefined, pattern: RegExp) =>
  typeof value === 'string' && pattern.test(value) ? value.toLowerCase() : null

/** Serves `/<address>` and `/games/<id>`: see the rewrites in next.config.ts. */
async function readRef(searchParams: Props['searchParams']) {
  const { id, address } = await searchParams
  return {
    id: matching(id, /^\d+$/),
    address: matching(address, /^0x[0-9a-f]{40}$/i),
  }
}

export async function generateMetadata({ searchParams }: Props): Promise<Metadata> {
  const { id, address } = await readRef(searchParams)
  if (!address && !id) return {}
  return { alternates: { canonical: address ? `/${address}` : `/games/${id}` } }
}

export default async function Page({ searchParams }: Props) {
  const { id, address } = await readRef(searchParams)
  const ref = address ?? id
  if (!ref) notFound()
  return <GamePage key={ref} gameRef={ref} baseUrl={baseUrl()} />
}
