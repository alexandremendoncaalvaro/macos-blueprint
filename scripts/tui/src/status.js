import * as p from '@clack/prompts';
import { SCRIPTS } from './config.js';
import { runLive } from './exec.js';

export async function showQuickStatus() {
  const code = await runLive(`${SCRIPTS}/dotfiles.sh`, ['status']);
  if (code !== 0) p.log.error('Status incomplete. Check the command output above.');
}
