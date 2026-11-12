import { expect, test } from 'claude-code/testing'
import { plain, tokens } from './text'

const text = (value: string) => ({ type: 'text', text: value })
const paragraph = (...content: unknown[]) => ({ type: 'paragraph', content })

test('plain returns a string as it is, and anything that is not text or ADF as an empty string', () => {
  expect(plain('Purpose\nShip it')).toBe('Purpose\nShip it')
  expect(plain(null)).toBe('')
  expect(plain(undefined)).toBe('')
  expect(plain(42)).toBe('')
})

test('plain puts a newline after each ADF block, so a heading never fuses with the next paragraph', () => {
  const adf = {
    type: 'doc',
    content: [
      { type: 'heading', content: [text('Purpose')] },
      paragraph(text('Ship it')),
      { type: 'bulletList', content: [{ type: 'listItem', content: [paragraph(text('one'))] }] },
    ],
  }

  expect(plain(adf)).toBe('Purpose\nShip it\none\n\n')
})

test('plain reads a hard break, a mention, and an inline card as the jq parser does', () => {
  const adf = {
    type: 'doc',
    content: [
      paragraph(text('a'), { type: 'hardBreak' }, text('b')),
      paragraph({ type: 'mention', attrs: { text: '@ann' } }, text(' see '), {
        type: 'inlineCard',
        attrs: { url: 'https://x.test/DEMO-1' },
      }),
    ],
  }

  expect(plain(adf)).toBe('a\nb\n@ann see https://x.test/DEMO-1\n')
})

test('tokens lower-cases, keeps an issue key whole, and drops a plural s', () => {
  expect(tokens('Fix DEMO-123 routes')).toEqual(['fix', 'demo-123', 'route'])
  expect(tokens('see demo-1 and OPS-22.')).toEqual(['see', 'demo-1', 'ops-22'])
})

test('tokens keeps status, class, and a word that ends in us, ss, or is', () => {
  expect(tokens('status class bonus crisis')).toEqual(['status', 'class', 'bonus', 'crisis'])
})

test('tokens drops stopwords and tokens of one character, and splits on anything outside a-z0-9', () => {
  expect(tokens('the cat is on a mat')).toEqual(['cat', 'mat'])
  expect(tokens('x y zed')).toEqual(['zed'])
  expect(tokens('well-known')).toEqual(['well', 'known'])
})

test('tokens keeps order and duplicates', () => {
  expect(tokens('route route payment route')).toEqual(['route', 'route', 'payment', 'route'])
})
