// Points are named as Go players do: columns A to T without I, rows 1 to 19 from the bottom.
// The API counts both from 0, and rows from the top.
const COLUMNS = 'ABCDEFGHJKLMNOPQRST'
const SIZE = COLUMNS.length
const STAR_LINES = [3, 9, 15]
const SYMBOLS = { B: 'X', W: 'O' }

export const pointName = ({ x, y }) => `${COLUMNS[x]}${SIZE - y}`

export function parsePoint(name) {
  const [, column, row] = /^([A-HJ-T])([1-9]|1\d)$/i.exec(name ?? '') ?? []
  return column && { x: COLUMNS.indexOf(column.toUpperCase()), y: SIZE - Number(row) }
}

/** The board as text. Dead stones are in lowercase. */
export function drawBoard(board, dead = []) {
  const isDead = new Set(dead.map(pointName))
  const symbol = (x, y) => {
    const stone = SYMBOLS[board[y][x]]
    if (stone) return isDead.has(pointName({ x, y })) ? stone.toLowerCase() : stone
    return STAR_LINES.includes(x) && STAR_LINES.includes(y) ? '+' : '.'
  }
  const header = `   ${[...COLUMNS].join(' ')}`
  const rows = board.map((row, y) => {
    const number = String(SIZE - y)
    const points = [...row].map((_, x) => symbol(x, y)).join(' ')
    return `${number.padStart(2)} ${points} ${number}`
  })
  return [header, ...rows, header].join('\n')
}

function neighbors({ x, y }) {
  return [
    { x: x - 1, y },
    { x: x + 1, y },
    { x, y: y - 1 },
    { x, y: y + 1 },
  ].filter(point => point.x >= 0 && point.x < SIZE && point.y >= 0 && point.y < SIZE)
}

/** The groups with a single liberty. */
export function groupsInAtari(board) {
  const seen = new Set()
  const groups = []
  for (let y = 0; y < SIZE; y++) {
    for (let x = 0; x < SIZE; x++) {
      const color = board[y][x]
      if (color === '.' || seen.has(pointName({ x, y }))) continue

      const stones = [{ x, y }]
      const liberties = new Set()
      seen.add(pointName({ x, y }))
      for (const stone of stones) {
        for (const next of neighbors(stone)) {
          const name = pointName(next)
          const state = board[next.y][next.x]
          if (state === '.') liberties.add(name)
          else if (state === color && !seen.has(name)) {
            seen.add(name)
            stones.push(next)
          }
        }
      }
      if (liberties.size === 1) {
        groups.push({ color, stones: stones.map(pointName), liberty: [...liberties][0] })
      }
    }
  }
  return groups
}
