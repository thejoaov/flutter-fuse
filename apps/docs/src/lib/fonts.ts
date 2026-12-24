import { Funnel_Display, Funnel_Sans, JetBrains_Mono } from 'next/font/google';

const display = Funnel_Display({ subsets: ['latin'], variable: '--font-funnel-display' });
const sans = Funnel_Sans({ subsets: ['latin'], variable: '--font-funnel-sans' });
const mono = JetBrains_Mono({ subsets: ['latin'], variable: '--font-jetbrains' });

export const fonts = `${display.variable} ${sans.variable} ${mono.variable}`;
