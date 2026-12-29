/** The address of the web app, without a trailing slash. For server code only. */
export const baseUrl = () => (process.env.BASE_URL || 'http://localhost:3001').replace(/\/+$/, '')
