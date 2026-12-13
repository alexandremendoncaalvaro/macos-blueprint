import * as p from '@clack/prompts';
import { SCRIPTS } from './config.js';
import { runLive, hasBin } from './exec.js';

export async function cleanupMenu() {
  const hasMole = hasBin('mo');

  const options = [
    { value: 'brew', label: 'Homebrew cache', hint: 'old versions and download cache' },
    { value: 'mise', label: 'mise',           hint: 'prune unused tool versions' },
  ];

  if (hasMole) {
    options.push(
      { value: 'mo-clean',     label: 'System caches',  hint: 'mo clean \u2014 logs, temp files' },
      { value: 'mo-purge',     label: 'Dev artifacts',  hint: 'mo purge \u2014 node_modules, target/, .build/' },
      { value: 'mo-installer', label: 'Old installers', hint: 'mo installer \u2014 leftover .dmg/.pkg files' },
    );
  }

  const tasks = await p.multiselect({
    message: 'What to clean up?',
    options,
    required: true,
  });

  if (p.isCancel(tasks)) return;

  const code = await runLive(`${SCRIPTS}/dotfiles.sh`, ['cleanup', ...tasks]);
  if (code !== 0) {
    p.log.error('Cleanup stopped. Check the command output above.');
    return;
  }
  p.log.success('Cleanup complete');
}
