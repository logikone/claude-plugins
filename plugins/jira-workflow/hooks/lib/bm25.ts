import { tokens } from './text'

// BM25 over documents in memory. The index and the ranking are pure functions, so the same
// documents and the same query give the same hits in the same order.

export type Doc = { id: string; summary: string; body: string }
/** `score` is BM25. `similarity` is the score over the best score the query can reach, at most 1. */
export type Hit = { id: string; score: number; similarity: number; matched: string[] }

const K1 = 1.2
const B = 0.75
/** A summary token counts this many times, in the term count and in the length of the document. */
const SUMMARY_WEIGHT = 3
const MAX_TERMS = 24
const MAX_MATCHED = 5

export type Index = {
  ids: string[]
  length: number[]
  average: number
  /** term -> document number -> weighted term count */
  postings: Map<string, Map<number, number>>
}

export function buildIndex(docs: readonly Doc[]): Index {
  const ids: string[] = []
  const length: number[] = []
  const postings = new Map<string, Map<number, number>>()
  let total = 0
  docs.forEach((doc, n) => {
    ids.push(doc.id)
    let size = 0
    const add = (term: string, weight: number) => {
      let list = postings.get(term)
      if (list === undefined) {
        list = new Map()
        postings.set(term, list)
      }
      list.set(n, (list.get(n) ?? 0) + weight)
      size += weight
    }
    for (const term of tokens(doc.summary)) add(term, SUMMARY_WEIGHT)
    for (const term of tokens(doc.body)) add(term, 1)
    length.push(size)
    total += size
  })
  return { ids, length, average: docs.length === 0 || total === 0 ? 1 : total / docs.length, postings }
}

const idf = (docs: number, holding: number): number => Math.log(1 + (docs - holding + 0.5) / (holding + 0.5))

/** The weight of one term in one document. */
const weight = (termIdf: number, count: number, length: number, average: number): number =>
  (termIdf * count * (K1 + 1)) / (count + K1 * (1 - B + (B * length) / average))

/**
 * Rank the documents against a query. Only a document that shares a term comes back. The
 * query keeps its `maxTerms` (24) highest-idf distinct terms, so a long query does not
 * lower a similarity. A term that no document holds ranks after every term that some
 * document holds, so it takes no slot from a term that can match. It still fills a slot
 * that is left over, because the query asked for it and no document can supply it. Hits
 * sort by score, then by id.
 */
export function rank(
  index: Index,
  query: string,
  opts: { limit?: number; accept?: (id: string) => boolean; maxTerms?: number } = {},
): Hit[] {
  const docs = index.ids.length
  const kept = [...new Set(tokens(query))]
    .map(term => {
      const holding = index.postings.get(term)?.size ?? 0
      return { term, held: holding > 0, idf: idf(docs, holding) }
    })
    .sort((a, b) => Number(b.held) - Number(a.held) || b.idf - a.idf || (a.term < b.term ? -1 : 1))
    .slice(0, opts.maxTerms ?? MAX_TERMS)
  if (docs === 0 || kept.length === 0) return []

  const scores = new Map<number, number>()
  for (const { term, idf: termIdf } of kept) {
    const list = index.postings.get(term)
    if (list === undefined) continue
    for (const [doc, count] of list) {
      scores.set(doc, (scores.get(doc) ?? 0) + weight(termIdf, count, index.length[doc]!, index.average))
    }
  }

  // The best score is that of a document made of the kept terms alone, once each.
  const best = kept.reduce((sum, k) => sum + weight(k.idf, 1, kept.length, index.average), 0)

  const accept = opts.accept
  const ranked = [...scores]
    .filter(([doc]) => accept === undefined || accept(index.ids[doc]!))
    .sort((a, b) => b[1] - a[1] || (index.ids[a[0]]! < index.ids[b[0]]! ? -1 : 1))
    .slice(0, opts.limit ?? Infinity)

  return ranked.map(([doc, score]) => {
    const matched = kept
      .flatMap(({ term, idf: termIdf }) => {
        const count = index.postings.get(term)?.get(doc)
        return count === undefined ? [] : [{ term, value: weight(termIdf, count, index.length[doc]!, index.average) }]
      })
      .sort((a, b) => b.value - a.value || (a.term < b.term ? -1 : 1))
      .slice(0, MAX_MATCHED)
      .map(m => m.term)
    return { id: index.ids[doc]!, score, similarity: Math.min(1, score / best), matched }
  })
}
