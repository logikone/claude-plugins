// Test support: which Atlassian connector a fake `$` has connected. The engine throws when no
// tool is connected under a server name, so a fake that answers for one server fails the other.
// No module of the plugin imports this file.

export type Dialect = 'v1' | 'v2'

export const V1_SERVER = 'claude.ai Atlassian'
export const V2_SERVER = 'claude.ai Atlassian MCP'

export const serverOf = (dialect: Dialect): string => (dialect === 'v2' ? V2_SERVER : V1_SERVER)

/** The error of `$.mcp.call` for a server name that has no connected tool. */
export const notConnected = (tool: string, server: string): Error =>
  new Error(`$.mcp.call: no connected MCP tool "${tool}" on a server named "${server}"`)

/** A handler that answers only for the connected server, and fails for every other name. */
export const only = <F extends (server: string, tool: string, args: never) => Promise<unknown>>(dialect: Dialect, call: F): F =>
  (async (server: string, tool: string, args: never) => {
    if (server !== serverOf(dialect)) throw notConnected(tool, server)
    return call(server, tool, args)
  }) as F
