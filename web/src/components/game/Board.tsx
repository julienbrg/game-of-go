'use client'

import { type KeyboardEvent, useRef, useState } from 'react'
import { useTranslation } from '@/hooks/useTranslation'
import type { Color } from '@/utils/api'
import { COLUMNS, SIZE, pointLabel, rowLabel } from '@/utils/board'
import styles from './Board.module.css'

export type Point = { x: number; y: number }

type BoardProps = {
  /** 19 strings: `board[y][x]` is `.`, `B` or `W` */
  board: string[]
  lastMove: Point | null
  /** Stones the proposed score leaves out */
  dead: Point[]
  /** A stone being played, not confirmed yet */
  pending: (Point & { color: Color }) | null
  playable: boolean
  onPlay: (point: Point) => void
}

const lines = Array.from({ length: SIZE }, (_, i) => i)
const stars = [3, 9, 15]
const LABEL_OFFSET = '-5.5%'

const position = (i: number) => `${(i * 100) / (SIZE - 1)}%`

const moves: Record<string, Point> = {
  ArrowLeft: { x: -1, y: 0 },
  ArrowRight: { x: 1, y: 0 },
  ArrowUp: { x: 0, y: -1 },
  ArrowDown: { x: 0, y: 1 },
}

export function Board({ board, lastMove, dead, pending, playable, onPlay }: BoardProps) {
  const t = useTranslation().game
  const grid = useRef<HTMLDivElement>(null)
  // Only one point is in the tab order, and the arrow keys move between points
  const [active, setActive] = useState<Point>({ x: 9, y: 9 })

  const deadPoints = new Set(dead.map(({ x, y }) => pointLabel(x, y)))

  const handleKeyDown = (event: KeyboardEvent) => {
    const move = moves[event.key]
    if (!move) return
    event.preventDefault()

    const x = Math.min(Math.max(active.x + move.x, 0), SIZE - 1)
    const y = Math.min(Math.max(active.y + move.y, 0), SIZE - 1)
    setActive({ x, y })
    grid.current?.querySelector<HTMLElement>(`[data-point="${x}-${y}"]`)?.focus()
  }

  return (
    <div className={styles.board} dir="ltr">
      <div
        ref={grid}
        className={styles.grid}
        role="grid"
        aria-label={t.board}
        onKeyDown={handleKeyDown}
      >
        <div aria-hidden="true">
          {lines.map(i => (
            <div key={`v${i}`} className={styles.vertical} style={{ left: position(i) }} />
          ))}
          {lines.map(i => (
            <div key={`h${i}`} className={styles.horizontal} style={{ top: position(i) }} />
          ))}
          {stars.flatMap(x =>
            stars.map(y => (
              <div
                key={`s${x}-${y}`}
                className={styles.star}
                style={{ left: position(x), top: position(y) }}
              />
            ))
          )}
          {lines.map(i => (
            <span
              key={`c${i}`}
              className={styles.label}
              style={{ left: position(i), bottom: LABEL_OFFSET, transform: 'translate(-50%, 50%)' }}
            >
              {COLUMNS[i]}
            </span>
          ))}
          {lines.map(i => (
            <span
              key={`r${i}`}
              className={styles.label}
              style={{ left: LABEL_OFFSET, top: position(i) }}
            >
              {rowLabel(i)}
            </span>
          ))}
        </div>

        {lines.map(y => (
          <div key={y} role="row">
            {lines.map(x => {
              const isPending = pending?.x === x && pending.y === y
              const isLast = lastMove?.x === x && lastMove.y === y
              const isDead = deadPoints.has(pointLabel(x, y))
              const stone = isPending
                ? pending.color
                : { B: 'black' as const, W: 'white' as const }[board[y][x]]
              const label = [
                pointLabel(x, y),
                stone ? { black: t.blackStone, white: t.whiteStone }[stone] : t.empty,
                isLast && t.lastMove,
                isDead && t.dead,
              ]

              return (
                <button
                  key={x}
                  type="button"
                  role="gridcell"
                  data-point={`${x}-${y}`}
                  aria-label={label.filter(Boolean).join(', ')}
                  aria-disabled={!playable}
                  tabIndex={active.x === x && active.y === y ? 0 : -1}
                  className={[
                    styles.point,
                    playable && styles.playable,
                    stone && styles[stone],
                    isPending && styles.pending,
                    isLast && styles.last,
                    isDead && styles.dead,
                  ]
                    .filter(Boolean)
                    .join(' ')}
                  style={{ left: position(x), top: position(y) }}
                  onFocus={() => setActive({ x, y })}
                  onClick={() => playable && onPlay({ x, y })}
                />
              )
            })}
          </div>
        ))}
      </div>
    </div>
  )
}
