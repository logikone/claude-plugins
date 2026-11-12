import { expect, test } from 'claude-code/testing'
import { buildIndex, rank } from './bm25'
import type { Doc } from './bm25'

// A corpus of five documents. The expected orders below were worked out by hand from
// BM25 with k1 = 1.2, b = 0.75, and a summary token that counts 3 times, before the code existed.
//   N = 5, average length 10. n(payment) = 3, n(routing) = 2.
//   Query "payment routing": d1 2.09, d3 1.40, d4 0.90, d2 0.56. d5 shares no term.
const corpus: Doc[] = [
  { id: 'd1', summary: 'payment routing fails', body: 'events route to wrong processor' },
  { id: 'd2', summary: 'update docs', body: 'payment page copy' },
  { id: 'd3', summary: 'routing table cleanup', body: '' },
  { id: 'd4', summary: 'payment processor timeout', body: 'retry payment' },
  { id: 'd5', summary: 'refactor logging', body: 'no relation' },
]
const ids = (hits: { id: string }[]) => hits.map(h => h.id)

test('a document that holds both terms ranks first, and a document with no shared term is absent', () => {
  const hits = rank(buildIndex(corpus), 'payment routing')

  expect(ids(hits)).toEqual(['d1', 'd3', 'd4', 'd2'])
})

test('a document with the rare term outranks one with only the common term, even with a higher term count', () => {
  const hits = ids(rank(buildIndex(corpus), 'payment routing'))

  expect(hits.indexOf('d3')).toBeLessThan(hits.indexOf('d4'))
})

test('a summary hit outranks a body hit of the same term', () => {
  // d1 holds payment in its summary, d2 holds it once in its body.
  const hits = ids(rank(buildIndex(corpus), 'payment'))

  expect(hits).toEqual(['d4', 'd1', 'd2'])
})

test('equal scores order by id, whatever order the documents came in', () => {
  const twins: Doc[] = [
    { id: 'b2', summary: 'same words here', body: '' },
    { id: 'a1', summary: 'same words here', body: '' },
    { id: 'c3', summary: 'other thing', body: '' },
  ]

  expect(ids(rank(buildIndex(twins), 'same words'))).toEqual(['a1', 'b2'])
})

test('the same input twice gives the same hits, scores included', () => {
  const index = buildIndex(corpus)

  expect(rank(index, 'payment routing')).toEqual(rank(index, 'payment routing'))
})

test('a document that equals the query has a similarity of 1, and every other hit has less', () => {
  const index = buildIndex([...corpus, { id: 'q', summary: 'payment routing', body: '' }])

  const hits = rank(index, 'payment routing')

  expect(hits[0]!.id).toBe('q')
  expect(hits[0]!.similarity).toBe(1)
  expect(hits.slice(1).every(h => h.similarity < 1)).toBe(true)
})

test('a query term that no document holds lowers the similarity', () => {
  const index = buildIndex(corpus)

  const known = rank(index, 'payment routing')[0]!
  const withUnseen = rank(index, 'payment routing zzzunseen')[0]!

  expect(withUnseen.id).toBe('d1')
  expect(withUnseen.similarity).toBeLessThan(known.similarity)
})

test('matched names at most 5 shared terms, by contribution, ties in alphabetical order', () => {
  const words = ['alpha', 'bravo', 'charlie', 'delta', 'echo', 'foxtrot', 'golf', 'hotel']
  const index = buildIndex([
    { id: 'all', summary: '', body: words.join(' ') },
    { id: 'none', summary: 'unrelated', body: 'text' },
  ])

  const hit = rank(index, words.join(' '))[0]!

  expect(hit.matched).toEqual(['alpha', 'bravo', 'charlie', 'delta', 'echo'])
})

test('a key token in the query finds the document that names that key', () => {
  const index = buildIndex([
    { id: 'd1', summary: 'Follow-up of DEMO-123 work', body: '' },
    { id: 'd2', summary: 'something else', body: '' },
  ])

  expect(ids(rank(index, 'DEMO-123'))).toEqual(['d1'])
})

test('accept filters before limit, and limit caps the list', () => {
  const index = buildIndex(corpus)

  expect(ids(rank(index, 'payment', { accept: id => id !== 'd4' }))).toEqual(['d1', 'd2'])
  expect(ids(rank(index, 'payment', { limit: 2 }))).toEqual(['d4', 'd1'])
})

test('an empty query, a query of stopwords, and an empty index return an empty list and never throw', () => {
  expect(rank(buildIndex(corpus), '')).toEqual([])
  expect(rank(buildIndex(corpus), 'the of and')).toEqual([])
  expect(rank(buildIndex([]), 'payment')).toEqual([])
})

// Query length. 100 documents hold 95 filler words each, and one document holds 5 rare words.
const fillers = Array.from({ length: 95 }, (_, j) => `filler${j}`)
const rare = ['rarealpha', 'rarebravo', 'rarecharlie', 'raredelta', 'rareecho']
const fillerCorpus: Doc[] = [
  ...Array.from({ length: 100 }, (_, i) => ({
    id: `f${String(i).padStart(3, '0')}`,
    summary: '',
    body: fillers.filter((_, j) => (i + j) % 10 !== 0).join(' '),
  })),
  { id: 'target', summary: rare.join(' '), body: '' },
]

test('a query keeps 24 terms: of 30 equally rare terms, the first 24 in alphabetical order find documents', () => {
  const names = Array.from({ length: 30 }, (_, i) => `term${String(i).padStart(2, '0')}`)
  const index = buildIndex(names.map((name, i) => ({ id: `x${String(i).padStart(2, '0')}`, summary: '', body: name })))
  const query = names.join(' ')

  const byDefault = ids(rank(index, query))

  expect(byDefault).toEqual(names.slice(0, 24).map((_, i) => `x${String(i).padStart(2, '0')}`))
  expect(rank(index, query, { maxTerms: 30 }).length).toBe(30)
})

test('a term that no document holds ranks after every term that some document holds, so it takes no slot from one', () => {
  const index = buildIndex([
    { id: 'd1', summary: 'payment routing', body: '' },
    { id: 'd2', summary: 'logging', body: '' },
  ])
  const dead = Array.from({ length: 30 }, (_, i) => `deadterm${i}`)

  const hits = rank(index, `${dead.join(' ')} payment`)

  expect(ids(hits)).toEqual(['d1'])
  expect(hits[0]!.matched).toEqual(['payment'])
})

test('the kept terms are the rarest ones: 30 common words do not push out a rare term', () => {
  const index = buildIndex(fillerCorpus)
  const query = `${fillers.slice(0, 30).join(' ')} rarealpha`

  const hit = rank(index, query, { limit: 1 })[0]!

  expect(hit.id).toBe('target')
  expect(hit.matched).toContain('rarealpha')
})

// The timing guard for the 10 s hook budget. The module's own code counts against it.
function seeded(seed: number) {
  let s = seed
  return () => (s = (s * 1664525 + 1013904223) % 4294967296) / 4294967296
}

test('indexing 5,000 documents of 120 words and 20 queries ends in under 1,500 ms', () => {
  const next = seeded(7)
  const vocabulary = Array.from({ length: 3000 }, (_, i) => `w${i.toString(36)}x`)
  const docs: Doc[] = Array.from({ length: 5000 }, (_, i) => ({
    id: `D-${i}`,
    summary: Array.from({ length: 8 }, () => vocabulary[Math.floor(next() ** 2 * vocabulary.length)]!).join(' '),
    body: Array.from({ length: 112 }, () => vocabulary[Math.floor(next() ** 2 * vocabulary.length)]!).join(' '),
  }))

  const started = Date.now()
  const index = buildIndex(docs)
  let hits = 0
  for (let q = 0; q < 20; q++) hits += rank(index, `${docs[q]!.summary} ${docs[q]!.body}`, { limit: 5 }).length
  const took = Date.now() - started

  expect(hits).toBe(100)
  expect(took).toBeLessThan(1500)
})
