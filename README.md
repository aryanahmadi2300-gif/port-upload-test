# port-upload-test

[![check](https://github.com/aryanahmadi2300-gif/port-upload-test/actions/workflows/check.yml/badge.svg)](https://github.com/aryanahmadi2300-gif/port-upload-test/actions/workflows/check.yml)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

Find out which of your server's ports are being throttled on upload.

Carriers do not throttle a host — they throttle a **port**. The same server can
push 20 MB/s out of port 8080 and crawl at 2 MB/s out of port 2083, on the same
line, at the same moment. Download often looks fine while upload collapses, so
an ordinary speed test tells you nothing.

This script uploads the same payload to each port in turn and compares what
actually went through.

## Usage

```bash
./port-upload-test.sh -H HOST -p PORT[,PORT...] [OPTIONS]
```

### Example

```console
$ ./port-upload-test.sh -H example.com -p 443,8080,2083 -s 10 -n 3

host:    example.com
ports:   443,8080,2083
payload: 10 MB x 3 runs

testing port 443   ... 18204 KB/s
testing port 8080  ... 17990 KB/s
testing port 2083  ... 3102 KB/s

PORT             UPLOAD   VS BEST   VERDICT
----             ------   -------   -------
443           18204 KB/s      100%   clean
8080          17990 KB/s       98%   clean
2083           3102 KB/s       17%   heavily throttled
```

Port 2083 is the problem. Move your traffic off it.

## Options

| Flag | Meaning | Default |
|------|---------|---------|
| `-H HOST` | Hostname or IP to test | required |
| `-p PORTS` | Comma-separated ports | required |
| `-s SIZE_MB` | Payload size per run, in MB | 5 |
| `-n RUNS` | Runs per port; the median is reported | 3 |
| `-S SCHEME` | `http` or `https` | `https` |
| `-u PATH` | Request path | `/` |
| `-t SECONDS` | Per-run timeout | 30 |
| `-k` | Skip TLS certificate verification | off |
| `-h` | Help | |

## How it works

Each run uploads a payload of random bytes with `curl` and keeps the upload rate
curl reports. Runs are repeated and the **median** is kept, so a single unlucky
run does not decide the result.

**The endpoint does not have to accept the upload.** An HTTP 404, 405 or 413 is
fine — the bytes still had to cross the network to earn that reply. Only a
failure to connect counts as a failure, and those ports are reported as
`unreachable`.

`VS BEST` compares each port with the fastest port **in this test**, not with
your line's rated speed. A port at 100% is not necessarily fast; it is just the
least bad one measured.

## Notes

- Test from the network you actually care about. Throttling is usually imposed
  by the carrier at the client end, so a result from a datacenter says nothing
  about what your users on a mobile network get.
- Use `-S http` for plain-HTTP ports. Testing port 80 with the default `https`
  will report it as `unreachable`, which is correct but easy to misread.
- A `-s` of 10 MB or more gives steadier numbers than the 5 MB default, at the
  cost of traffic. With `-n 3` and three ports, `-s 10` moves about 90 MB.
- Rates are what `curl` measured end to end, so they include TLS handshake and
  server-side acceptance. That is deliberate: it is what your users experience.

## Requirements

`bash` 4 or newer, `curl`, and `/dev/urandom`. Works on Linux, macOS, WSL and
Git Bash on Windows.

## License

MIT. See [LICENSE](LICENSE).
