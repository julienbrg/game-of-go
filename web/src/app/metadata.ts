import { Metadata } from 'next'
import { baseUrl } from '@/utils/baseUrl'

export const metadata: Metadata = {
  metadataBase: new URL(baseUrl()),

  title: 'Game of Go',
  description: 'Solidity implementation of the Game of Go',

  keywords: ['Game of Go', 'w3pk', 'WebAuthn', 'Next.js', 'Web3', 'Ethereum'],
  authors: [{ name: 'W3HC', url: 'https://github.com/w3hc' }],

  openGraph: {
    title: 'Game of Go',
    description: 'Solidity implementation of the Game of Go',
    siteName: 'Game of Go',
    images: [
      {
        url: '/huangshan.png',
        width: 1200,
        height: 630,
        alt: 'Solidity implementation of the Game of Go',
      },
    ],
    locale: 'en_US',
    type: 'website',
  },

  twitter: {
    card: 'summary_large_image',
    title: 'Game of Go',
    description: 'Solidity implementation of the Game of Go',
    images: ['/huangshan.png'],
    creator: '@julienbrg',
  },

  robots: {
    index: true,
    follow: true,
    googleBot: {
      index: true,
      follow: true,
      'max-video-preview': -1,
      'max-image-preview': 'large',
      'max-snippet': -1,
    },
  },

  verification: {
    google: 'your-google-site-verification',
  },
}
