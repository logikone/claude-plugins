// Text for ranking. `plain` turns a Jira description into text. `tokens` turns text into
// the terms that the BM25 index counts. Both are pure.

const BLOCKS = new Set(['paragraph', 'heading', 'listItem', 'codeBlock', 'tableCell', 'tableHeader', 'rule'])

type Node = { type?: unknown; text?: unknown; attrs?: { text?: unknown; url?: unknown }; content?: unknown }

/** Atlassian Document Format to text, one line per block. It is the `adf_text` of `scripts/jw-sections.jq`. */
function adf(node: unknown): string {
  if (Array.isArray(node)) return node.map(adf).join('')
  if (typeof node !== 'object' || node === null) return ''
  const n = node as Node
  if (n.type === 'text') return typeof n.text === 'string' ? n.text : ''
  if (n.type === 'hardBreak') return '\n'
  if (n.type === 'mention') return typeof n.attrs?.text === 'string' ? n.attrs.text : ''
  if (n.type === 'inlineCard') return typeof n.attrs?.url === 'string' ? n.attrs.url : ''
  const inner = Array.isArray(n.content) ? n.content.map(adf).join('') : ''
  return inner + (typeof n.type === 'string' && BLOCKS.has(n.type) ? '\n' : '')
}

/**
 * The text of a Jira description. A string stays as it is, and an ADF object becomes
 * text with a newline after each block. Anything else is an empty string.
 */
export function plain(description: unknown): string {
  if (typeof description === 'string') return description
  if (typeof description === 'object' && description !== null) return adf(description)
  return ''
}

const STOPWORDS = new Set(
  'the a an and or of to in on for with is are be this that it as at by from we you not'.split(' '),
)

// An issue key stays whole. Every other run of letters and digits is a word.
const TERM = /[A-Za-z][A-Za-z0-9]+-\d+|[A-Za-z0-9]+/g
const KEY = /^[a-z][a-z0-9]+-\d+$/

function stem(word: string): string {
  if (word.length <= 3 || !word.endsWith('s')) return word
  return word.endsWith('ss') || word.endsWith('us') || word.endsWith('is') ? word : word.slice(0, -1)
}

/**
 * The terms of a text, in order, with duplicates. It lower-cases, keeps an issue key
 * such as `DEMO-123` whole, drops stopwords and one-character tokens, and drops a plural `s`.
 */
export function tokens(text: string): string[] {
  const out: string[] = []
  for (const match of text.match(TERM) ?? []) {
    const word = match.toLowerCase()
    if (KEY.test(word)) {
      out.push(word)
      continue
    }
    if (word.length < 2 || STOPWORDS.has(word)) continue
    out.push(stem(word))
  }
  return out
}
