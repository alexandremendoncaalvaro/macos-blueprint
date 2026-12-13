import { execSync, spawn } from 'node:child_process';

/** Spawn a command with inherited stdio (for interactive / streaming output). */
export function runLive(cmd, args) {
  return new Promise((resolve) => {
    const child = spawn(cmd, args ?? [], { stdio: 'inherit', shell: !args });
    child.on('close', (code) => resolve(code ?? 1));
    child.on('error', () => resolve(1));
  });
}

/** Check if a binary is available on PATH. */
export function hasBin(name) {
  try {
    execSync(`command -v ${name}`, { stdio: 'pipe' });
    return true;
  } catch {
    return false;
  }
}
