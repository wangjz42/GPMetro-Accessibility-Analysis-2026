import { defineConfig } from 'vite';
import { svelte } from '@sveltejs/vite-plugin-svelte';

// base: './' lets the built site work from any folder (GitHub Pages, Netlify, etc.)
export default defineConfig({
  base: './',
  plugins: [svelte()]
});
