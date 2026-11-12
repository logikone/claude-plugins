import type { Run } from './script'

// Fakes for tests of the mirror modules: an `fs` noun over a map of path to text, an `env`
// noun, and an answer for `rm`. No module of the plugin imports this file.

export const envOf = (vars: Record<string, string>) => ({ get: async (name: string) => vars[name] })

/** An `fs` noun over `files`. It records each written path in `opts.log`, and `failWrite` makes a write reject. */
export function memoryFs(files: Record<string, string>, opts: { failWrite?: (path: string) => boolean; log?: string[] } = {}) {
  return {
    read: async (path: string) => {
      const text = files[path]
      if (text === undefined) throw new Error(`ENOENT ${path}`)
      return text
    },
    write: async (path: string, text: string) => {
      if (opts.failWrite?.(path) === true) throw new Error(`EIO ${path}`)
      opts.log?.push(path)
      files[path] = text
    },
    exists: async (path: string) => files[path] !== undefined,
    list: async (dir: string) =>
      Object.keys(files)
        .filter(p => p.startsWith(`${dir}/`) && !p.slice(dir.length + 1).includes('/'))
        .map(p => ({ name: p.slice(dir.length + 1), kind: 'file', size: files[p]!.length, mtimeMs: 0, isLink: false })),
  }
}

/** The answer of a `process` fake for `rm -f` and `rm -rf`: it deletes from `files`. Any other command is not its to answer. */
export const rmAnswer =
  (files: Record<string, string>) =>
  (argv: readonly string[]): Run | undefined => {
    if (argv[0] !== 'rm') return undefined
    for (const path of argv.slice(2)) {
      for (const key of Object.keys(files)) if (key === path || key.startsWith(`${path}/`)) delete files[key]
    }
    return { exitCode: 0, stdout: '', stderr: '' }
  }
