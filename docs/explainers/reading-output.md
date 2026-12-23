# Reading a program's output

How bytes get from a program to the terminal, and why that is more than a
loop round `read`.

## What makes it slow

A read of a pty's master returns about a kilobyte, however large the buffer
it is given, and a program with more to print waits until that read is made.
So the speed of a flood is set by two things: how soon the next read comes,
and whether it has to wait for the last kilobyte to be parsed.

## The next read comes soon

`Pty.readLingering` asks again for ten microseconds, then sleeps in `poll`
for up to a millisecond, before it says there is nothing. A program in full
flow writes again within microseconds, sooner than any way of sleeping can
wake. Only a read of 512 bytes or more is followed by a wait: a prompt, a
spinner or an echo is shorter, and goes straight back to its dispatch
source, which costs nothing.

One visit to the tty ends after 8 ms whatever is left. The child's exit is
reported on the same queue, and a program left printing behind it would hold
that up.

## Parsing moves out of the way when it is the slow part

`OutputHandoff` parses where it reads until parsing takes longer than the
tty does, about 2.5 µs a kilobyte. Then it copies output to a buffer that a
second queue parses, and the program fills the tty again meanwhile. It
judges every 256 KB, and takes parsing back when that is quick again. Plain
text never leaves the first queue: the copy and the wake cost more than they
save.

- **Order**: output is parsed in place only once the second queue has
  finished everything before it.
- **^C**: at most two buffers of 128 KB are ahead of the parser, a few
  milliseconds of output. A full buffer stops the reading, which stops the
  program, as before.
- **Exit**: the exit is reported once everything read has been parsed.

## Only a few panes at once

Reading ahead spends a second core to finish sooner. With a flood in twelve
panes there is no second core: all twelve finished later, for half as much
CPU again. So `ReadAheadSlots` lets a quarter of the Mac's cores' worth of
panes read ahead, and the rest read and parse in place. A pane holds its
slot for one visit to the tty, so they take turns.

## A frame still gets its turn

The second queue parses with nothing in between, so it asks for the
terminal's lock again the moment it lets go. A plain lock gives it straight
back, and a frame waited 1 to 3 ms. `TerminalLock` is taken in turns: whoever
comes next waits holding `turn`, and the parser queues behind it. It parses
4 KB at a time, so a frame waits about a tenth of a millisecond at worst.

## Where

| | |
| --- | --- |
| Reads, lingering, writes that never wait | `TTYPty/Pty.swift` |
| The two dispatch sources and the exit | `TTYPty/PtyProcess.swift` |
| Parsing on a second queue | `TTYPty/OutputHandoff.swift` |
| The lock | `TTYSession/TerminalLock.swift` |

## What bit us

- **The master stays non-blocking.** A blocking read is the quickest way to
  wait, but the flag belongs to the descriptor, so a write would block too,
  and replies are written under the terminal lock.
- **Measure a frame's wait, not only the speed.** The first version printed
  faster and made every frame late.
- **Measure a dozen panes, not only one.** That is where it cost most.
