# Pop-11 and the Robot Army

**Edition 1.11, December 2026** — David J. Kordsmeier and Claude.

An introduction to Poplog and Pop-11 built around one running example: a
fleet of robots commanded from a live Poplog session by an AI agent. It
covers the two-level virtual machine, a quickstart, the core language, the
fleet's programs (telemetry triage, the command post, signed orders), the
five front-ends (Pop-11, Prolog, Common Lisp, Standard ML, Forth) as the five
robots on the cover, how to host a language of your own, the C interface, and
shipping the fleet: in Docker, onto SELinux hosts, and to Windows 11.
The programs are in `examples/robotarmy/`. Cover art by David J. Kordsmeier.
Written by Kordsmeier and Claude (Anthropic) together in Claude Code.

    make            # -> poplog-book.pdf   (typeset, for printing)
    make html       # -> poplog-book.html  (one self-contained HTML5 file)
    make all        # both

## Building

The build uses [tectonic](https://tectonic-typesetting.github.io), which is a
single binary and downloads the TeX packages the document needs on first run:

    brew install tectonic          # macOS
    cargo install tectonic         # anywhere with Rust

The HTML edition is built by `tools/book-html.sh`, which needs
[pandoc](https://pandoc.org) and nothing else:

    brew install pandoc

It reads the same `.tex` sources the PDF is built from — there is no second
copy of the text — and writes a single `poplog-book.html`: no JavaScript, no
external CSS, no web fonts, every figure inlined as a data URI. It opens from
a `file://` URL, from a static host or from inside a zip, and it prints. Two
extra tools are used when they are present and skipped when they are not:
`tectonic` + `pdftocairo` re-render the one TikZ figure, and ImageMagick
re-sizes the cover for the web. Both outputs are committed under
`figures/web/`, so an ordinary build needs only pandoc.

Why not `tex4ht`/`make4ht`, the usual LaTeX-to-HTML route: it wants a full
TeX installation, and this tree uses tectonic precisely so that it does not
need one.

Any other LaTeX distribution works as well — the document is plain LaTeX with
common packages (`geometry`, `listings`, `tcolorbox`, `hyperref`, `titlesec`,
`fancyhdr`, `booktabs`, `multicol`, `inconsolata`):

    latexmk -pdf poplog-book.tex

## Layout

| File | What it is |
| --- | --- |
| `poplog-book.tex` | Master file — document class, and the chapter includes |
| `version.tex` | The edition number and date — bump here only |
| `preamble.tex` | Page geometry, palette, headings, listing languages, callout box |
| `ch00-title.tex` | Title page and colophon |
| `ch01-why.tex` … `ch11-next.tex` | The eleven chapters |
| `ch12-appendix.tex` | Appendix A — cheat sheet, mishap decoder |
| `figures/` | Cover art and screenshots (screenshots cropped from `docs/images/`) |
| `figures/web/` | Derived, for the HTML edition only: the TikZ figure as SVG, the cover re-sized. Regenerated when its source is newer; kept apart from the print originals so an HTML build does not dirty the PDF |
| `pop11.xml` | Pop-11 syntax definition for pandoc, so the HTML edition highlights the book's own language. Its keyword list mirrors the one `preamble.tex` gives `listings` — keep the two in step |

## On the examples

Every Pop-11, Forth, Prolog, Common Lisp and Standard ML listing in the book
was executed against this tree (Apple Silicon, macOS `arm64`) while the text
was written, and the transcripts shown are the outputs obtained. When a
listing changes, re-run it rather than assuming — several of the traps
documented in the text were found exactly that way.

Measurements quoted in Chapter 1 come from `BENCHMARKS.md`; the
compile-throughput and image-restore figures were measured directly and are
reproducible from the listings in §1.2 and §1.4.

## Publishing

`tools/gen-docs.sh` copies both editions into `dist/docs/` and links them from
the documentation-site index when they are present, so a built book is
published with the site at <https://iotone.github.io/poplog/>:

| | URL |
| --- | --- |
| HTML | <https://iotone.github.io/poplog/poplog-book.html> |
| PDF | <https://iotone.github.io/poplog/poplog-book.pdf> |

The index links the HTML first and offers the PDF as the download, and the
HTML edition is listed in `sitemap.xml` (the PDF is not — a sitemap is for
pages). Both are committed, so CI needs neither a TeX toolchain nor pandoc.

Because the HTML edition is one file with nothing external in it, it can also
be linked or embedded from anywhere else — a course page, a wiki, a Google
Sites page — with no build step and nothing to break: the link above is all
that is needed. An `<iframe>` pointing at the same URL works for embedding it
in place.

## Versions

The edition is set once, in `version.tex`, and appears on the title page,
in the page footer, in the PDF metadata and here. Bump it for a new edition
and tag the commit `book-v<edition>`.

| Edition | Date | Notes |
| --- | --- | --- |
| 1.0 | September 2026 | First edition: the Robot Army theme, six runnable examples, VM diagram, CC0. |
| 1.1 | September 2026 | Chapter 8, "The fleet rewrites itself": UDP transport, Forth/Pop-11/VM-spec code mobility between machines, and the swarm demo. Verified between macOS arm64 and Linux x86-64. |
| 1.2 | September 2026 | Corrects chapter 8. The swarm's order-parameter table in 1.1 was an artefact: `net_poll` was built on `sys_input_waiting`, which is blind on datagram sockets, so the coupling never fired and the robots free-ran. Fixed with `sys_device_wait`; real measurements substituted. The cross-machine result is also corrected — machine-local groups lock, the clusters beat, and the fleet never globally settles. Adds a live watcher and a third machine (Raspberry Pi, aarch64). |
| 1.3 | September 2026 | Adds §8.6, backtracking across machines: the chain of command split over three nodes, with `remote_commands/2` written in Pop-11 as a nondeterministic Prolog predicate. Verified on macOS arm64, Linux x86-64 and a Raspberry Pi. |
| 1.4 | September 2026 | Corrects §8.5 again. The cross-machine beating is not a latency effect: when the link became five times faster the result was unchanged. The cause is that machines disagree about how long a tick takes (macOS 25.1 ms against 20.1 ms elsewhere at a nominal 20 ms), so the fleet partitions along clock rate rather than network topology — two machines whose ticks match lock across the network at 0.952. |
| 1.5 | September 2026 | Fixes what 1.4 diagnosed. Robots now advance by measured elapsed time (`sys_microtime`) instead of a nominal tick, and broadcast their rate so a listener can extrapolate from its own arrival stamp — no shared epoch, no NTP. Across two machines with a 25% tick-rate difference, R goes from 0.665 (swinging 0.002–0.976) to 0.990 (spread 0.003). |
| 1.6 | September 2026 | Confirms the 1.5 fix on the full fleet: six robots across three machines and three architectures hold R = 0.972 (spread 0.005), against 0.690 swinging 0.309–0.977 before. Over one 40 s run the machines completed 1601, 1942/1944 and 1978 ticks respectively and agreed anyway. |
| 1.7 | September 2026 | Re-measures the single-machine swarm table under the clock-based code of 1.5, which no longer reproduces the old phase values, and re-cuts the figure from that run. Rows are now elapsed seconds rather than tick numbers, since a tick is not a fixed amount of time and so is not an axis. |
| 1.8 | September 2026 | Adds §8.7, a knowledge base of sightings that expires, windows and dedups — ages on the wire rather than timestamps, expiry owned by each node, dedup by sequence. Adds §8.8, a classifier small enough to be honest: trained in Pop-11 at 275 samples/sec, inferring at 9121/sec without the autograd graph, identical to six decimals on three architectures. |
| 1.9 | October 2026 | Brings Appendix A up to date: it had not changed since 1.1, so its example table listed 7 of the 24 files in `examples/robotarmy/` and none of the networked ones chapter 8 is about. Adds the nine files from 1.1-1.8 and a datagram section, including why a poll must use `sys_device_wait` rather than `sys_input_waiting`. Every form in the appendix was executed against the tree while checking this. |
| 1.10 | October 2026 | New Chapter 9, *The fleet takes counsel*: typed judgment via `ts_eval` — a hosted adviser (Jev) and a local one (Laya, MLX on the command post's GPU) behind one call site, with `examples/robotarmy/counsel.p` run live for every transcript shown, including the one where the adviser gets the human-gate wrong. Records the measured order-sensitivity of both advisers and why the client keeps insertion order. Chapters renumber: next → 10, appendix file → `ch11-appendix.tex`. New chapter robot. |
| 1.11 | December 2026 | New Chapter 10, *The fleet ships*: the fleet in Docker with its default security settings, built by `examples/robotarmy/Dockerfile`, and the swarm with one robot per container (`swarm-docker.sh`), run live on Linux x86-64 for every transcript shown. Why it could not before: the heap was the program break, made executable through `personality(2)`, which Docker's seccomp refuses, while SELinux refuses re-opening its guard page; the fixed heap reserve that replaced it, the libX11 constructor that got there first, and the glibc floor of the re-blessed seeds. Windows 11 as an experimental native Cygwin port, with its results quoted from the port's validation record. Chapter 1's platform table and the Quickstart gain Docker and Windows. Chapters renumber: next → 11, appendix file → `ch12-appendix.tex`. Two new chapter robots. |

## Licence

Written 2026 by David J. Kordsmeier, Claude and the Poplog contributors. To the
extent possible under law, the authors have waived all copyright and related
rights to the book — text, listings, diagrams and cover art — under
[CC0 1.0 Universal](https://creativecommons.org/publicdomain/zero/1.0/); the
full legal text is in `LICENSE` in this directory. The example programs in
`examples/robotarmy/` are part of the Poplog source tree and carry its
licence.
