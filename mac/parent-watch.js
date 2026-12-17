'use strict';

// Preloaded into the bridge (node --require) by the Mac app. The app holds the
// other end of stdin, so stdin closing means the app has gone, even if it
// crashed. Shut down cleanly then, rather than keep running with no window.
process.stdout.on('error', () => {});
process.stderr.on('error', () => {});

let stopping = false;
const stop = () => {
  if (stopping) return;
  stopping = true;
  process.kill(process.pid, 'SIGTERM');
};
process.stdin.on('end', stop);
process.stdin.on('close', stop);
process.stdin.on('error', stop);
process.stdin.resume();
