export const SIZE = 19

/** Columns skip the letter I, so that it isn't mistaken for 1 or J. */
export const COLUMNS = 'ABCDEFGHJKLMNOPQRST'

/** The API counts rows from the top, Go players from the bottom. */
export const rowLabel = (y: number) => String(SIZE - y)

export const pointLabel = (x: number, y: number) => COLUMNS[x] + rowLabel(y)
