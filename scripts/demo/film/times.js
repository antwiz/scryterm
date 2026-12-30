// The film's clock. The music is 120 beats a minute, so a beat is half a second
// and a bar two. Every piece is a whole number of bars, so they join in any
// order and still land on the beat.
export const BEAT = 0.5, BAR = 2;

// When things land in the takes, in seconds into each: the agent's lines and
// its files' lights in `agent`, and it reading the tests in `tests`. A retake
// starts within a tenth of a second of the last, but look again after a change
// to pane.py.
const TAKES = { lines: [0.75, 0.83, 0.92, 1.25], writes: [2.8, 4.32, 5.85, 7.36, 8.57], read: 4.36 };

// The agent's take is played a touch faster or slower between its lights, so
// that each lands on a beat of the piece it is in.
export const WRITES = [2.5, 4, 5.5, 7, 8], READ = 3;
export const LINES = TAKES.lines.map((at) => (at - 0.55) * 1.12);
const KEYS = [[0, 0.55], ...TAKES.writes.map((at, i) => [WRITES[i], at - 0.03]), [10, 10.6], [14, 12.8]];
export function agentTake(t) {
  const i = Math.max(0, Math.min(KEYS.length - 2, KEYS.findLastIndex((key) => key[0] <= t)));
  const [a, b] = [KEYS[i], KEYS[i + 1]];
  return a[1] + (b[1] - a[1]) * (t - a[0]) / (b[0] - a[0]);
}
export const testsTake = (t) => t - READ + TAKES.read;
