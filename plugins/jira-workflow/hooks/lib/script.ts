import type { EngineInterface } from 'claude-code'

/**
 * The part of the engine object `$` that the lib modules use. A real `$` fits,
 * and so does a plain object in a unit test.
 */
export type Ctx = Pick<EngineInterface, 'plugin' | 'process' | 'mcp' | 'fs' | 'clock' | 'ui' | 'tool' | 'env'>

export type Run = { exitCode: number; stdout: string; stderr: string }

/**
 * Run one script of this plugin with bash. A non-zero exit code comes back as a
 * value, because the scripts use exit codes 1 to 3 as answers. A process that
 * cannot start rejects.
 */
export async function runScript(
  $: Ctx,
  name: string,
  args: readonly string[],
  init?: { cwd?: string; stdin?: string; timeoutMs?: number },
): Promise<Run> {
  const ran = await $.process.run(['bash', `${$.plugin.root}/scripts/${name}`, ...args], init)
  // The engine keeps the first 4 MiB of an output and drops the rest. Parsing the cut
  // text would give a smaller result, so a cut output is an error.
  if (ran.isStdoutTruncated) {
    throw new Error(`${name} ${args[0] ?? ''} printed more than 4 MiB, and the engine cut the output`.replace('  ', ' '))
  }
  return { exitCode: ran.exitCode, stdout: ran.stdout, stderr: ran.stderr }
}
