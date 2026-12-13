import * as p from '@clack/prompts';
import { runLive } from './exec.js';
import { SCRIPTS } from './config.js';

export async function updateAll() {
  const code = await runLive(`${SCRIPTS}/dotfiles.sh`, ['update']);
  if (code !== 0) p.log.error('Update interrupted. Check the command output above.');
}
