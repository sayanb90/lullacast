# Connection server

Introduces a Station and its Caregivers when they are not on the same Wi-Fi. It passes setup messages between them and hands out
short-lived access to Cloudflare's relay. Sound and video never go through it.

**State:** built and tested, not deployed. The app does not use it yet.

## Run and check it

Needs Go 1.27, and Docker for the container.

    go vet ./... && go test -race ./...
    docker compose up --build        # http://127.0.0.1:8080, relay off

Phones need `wss://`, so an HTTPS proxy goes in front. It must add the caller's address as the last entry of `X-Forwarded-For`, and it
should not log addresses either.

| Setting | Default | What |
|---|---|---|
| `LISTEN` | `:8080` | |
| `TRUST_PROXY` | off; `true` in `compose.yml` | Take the caller's address from `X-Forwarded-For`. Without it, everyone behind the proxy shares one address's limits |
| `MAX_CONNECTIONS` | 2000 | |
| `MAX_CONNECTIONS_PER_ADDRESS` | 100 | |
| `LOST_AFTER` | `45s` | How long without a heartbeat before a Station is reported |
| `CLOUDFLARE_TURN_KEY_ID`, `CLOUDFLARE_TURN_KEY_TOKEN` | none | Without them the relay is off. Put them in `.env`, which git ignores |
| `RELAY_MONTHLY_CAP` | none, required with a key | Relay credentials per calendar month (UTC) |
| `RELAY_TTL` | `12h` | How long one credential works. Cloudflare allows up to `48h` |
| `STATE_FILE` | `/data/relay.json` | |

The container is limited to 96 MB of memory, a quarter of one processor and 15 MB of logs.

## Who may use a station id

The pairing secret is in the QR code, so every Caregiver has it. It cannot prove that a phone is the *Station*. So there are two proofs:

1. **The Station has its own key.** It makes a random Ed25519 key pair, keeps the private half on the phone, and uses a hash of the
   public half as its station id. To claim the id it sends the public key and signs a fresh number from the server. The server
   checks that the key hashes to the id. Taking over an id means finding another key with the same 128-bit hash.
2. **Caregivers use a key derived from the pairing secret** (HKDF-SHA-256, one way, to an Ed25519 key). The Station computes the same
   key and gives the server its public half, inside its own signature. A Caregiver signs a fresh number with the private half.

What follows from this:

- The id proves itself, so the server stores no list of claims. There is no "first to claim it wins", and a restart loses nothing.
- Somebody who only knows a station id can neither be that Station nor join it.
- A Caregiver, or someone who photographs the QR code, can join but cannot claim the id. To remove a lost phone, the Station makes a new
  pairing secret. It can keep its id.
- A recorded proof is useless, because the server's number is new every time.
- Deriving the Station's key from the pairing secret would have been simpler, but then any Caregiver could pose as the Station.

The app must change for this: today's station id is random, not a hash of a key.

**The server can learn:** station ids and public keys; network addresses; when phones connect and how many; the size and timing of
messages. It could also **read** the messages, because they are signed, not encrypted: Caregiver names, the phones' network
addresses, battery level and whether the microphone hears. This code does not look at, keep or log them.

**The server cannot learn or do:** it never sees the pairing secret, and guessing it from the join key means guessing 256 random bits. So
it cannot change a message, pose as either phone, or hear or see anything: the keys that protect the media are pinned by signed
messages. It can refuse to pass messages on, which is why the Caregiver's own alarm must never depend on it.

## Protocol

A WebSocket at `/v1/link`, text messages only. Messages for the server are JSON. Phones ignore types and fields they do not know, and
so does the server.

| Direction | Message | |
|---|---|---|
| to phone | `{"type":"challenge","nonce":N}` | First, always |
| from Station | `{"type":"station","key":K,"join":J,"sig":S}` | Within 10 seconds |
| from Caregiver | `{"type":"caregiver","station":ID,"sig":S}` | Within 10 seconds |
| to phone | `{"type":"ready","beat":10}` | Accepted. Send a beat every 10 seconds |
| from phone | `{"type":"beat"}` | |
| to Station | `{"type":"joined","channel":7}`, `{"type":"left","channel":7}` | A Caregiver came or went |
| from Station | `{"type":"drop","channel":7}` | Turn one Caregiver away, after sending what is queued |
| from phone | `{"type":"bye"}` | Stopping on purpose: no alert |
| from phone | `{"type":"relay"}` | Asks for relay access |
| to phone | `{"type":"relay","iceServers":[…],"ttl":43200}` | Give the list to WebRTC as it is |
| to phone | `{"type":"relay","error":E}` | `off`, `cap`, `too-fast` or `unavailable`. Carry on without a relay |
| both ways | `7:<frame>` | A frame for or from channel 7. On a Caregiver's side the channel is always `0` |

Everything after the first `:` is passed on byte for byte. On Wi-Fi the two nonces for `SignedFrames` travel in the address and the
first message; here each phone sends its nonce as its first frame. If the server changed one, the signatures would simply not match.

**A Station must send its beat only while its microphone is hearing.** Then a deaf Station is reported just like a dead one, and the
server does not have to be told which. Caregivers beat only to keep their place.

`ID` is the first 16 bytes of SHA-256 of the Station's public key. Keys, signatures, ids and nonces are base64url without padding.
The signed texts, with `\n` for a line break, are:

    lullacast/station/v1\nNONCE\nJOIN_PUBLIC_KEY
    lullacast/caregiver/v1\nNONCE\nID

The join key's Ed25519 seed is HKDF-SHA-256 of the pairing secret, no salt, info `lullacast/join/v1`, 32 bytes.
`internal/claim/claim_test.go` has example values for the app's tests.

| Close code | Meaning | The phone should |
|---|---|---|
| 1001 | Server restarting | Reconnect |
| 1009 | Frame over 64 KB | Treat as a bug |
| 4400, 4401 | Bad message, bad proof | Not retry |
| 4403 | Three Caregivers already | Say so |
| 4404 | The Station is not connected | Retry, waiting longer each time |
| 4408 | Nothing heard for `LOST_AFTER` | Reconnect |
| 4409 | The same Station connected again | **Not** reconnect, or the two would take turns for ever |
| 4410 | The Station disconnected | Retry |
| 4411 | The Station turned this Caregiver away | Not retry |
| 4429, 4430 | Sending too fast, reading too slowly | Wait, then reconnect |

HTTP status 429 means too many connections. Losing this connection says nothing about the media between the phones, so the app must
keep a working session going when it closes.

## Limits

| | At once | Then |
|---|---|---|
| Frame | 64 KB | |
| One connection sends | 128 KB, 200 messages | 512 bytes and 5 messages a second |
| One network address sends | 2 MB | 2 KB a second |
| One network address connects | 60 times | once every 2 seconds |
| One network address asks for the relay | 10 times | 10 an hour |

An IPv6 address counts as its `/64`. The steady rate of a connection is 4 kbit/s, below the 6 kbit/s of the thinnest speech codec. The
allowance at the start would carry about nine minutes of such speech, and somebody determined could spread it over several
connections, up to 16 kbit/s for one address. Video and normal sound do not fit.

A connection that breaks a limit is closed, not thinned out: a missing frame would break the phones' signatures anyway.

## The relay cap

Each credential is counted in the state file *before* it is asked for, so a crash can waste one but never exceed the cap. If the file
cannot be read or written, none is issued. A request Cloudflare clearly refuses is handed back.

- **The cap counts credentials, not gigabytes.** Cloudflare offers no traffic limit to set. One credential can carry any amount until it
  expires, so the cap limits the bill only roughly.
- Until accounts exist, anyone can make up a Station and ask for relay access. The limit per address slows them down, and the cap
  stops them, but they would use up everyone's month.
- After `RELAY_TTL` Cloudflare ends a relayed session. The app must ask again before then. At the cap that is refused, so a session on
  the relay ends, and the Caregiver's alarm sounds. The default covers a night.

The Cloudflare request is written from [its documentation](https://developers.cloudflare.com/realtime/turn/generate-credentials/) and
tested against a fake. It has never been sent to Cloudflare.

## When a Station goes quiet

After `LOST_AFTER` without a beat the server calls `Reporter.StationLost` once, whether or not the Station is still connected. A Station
that reconnects in time, or said goodbye, is not reported. For now the reporter only writes a log line. Push alerts will replace it.

Known gap: after a restart the server does not remember which Stations it was watching. One that dies during the restart is not
reported. The Caregiver's own alarm, after 30 seconds, still sounds. Close this gap when push alerts are built.

## Storage and logs

One small file holding the month and the number of relay credentials issued. Everything else is in memory. No database.

Logs say that a connection numbered 12 joined as a Station, left, or was refused, and why, in fixed words. They hold no ids, codes, secrets,
addresses, names or messages. `privacy_test.go` goes through each kind of log line and looks for them.

## Load test

    docker compose up --build --detach --wait
    go run ./loadtest -container lullacast-api-1

1,000 idle Stations, each beating every 10 seconds, on the container with the limits above. Measured on 2026-12-25 on a 4-processor
Linux machine, without TLS:

| | |
|---|---|
| Memory before | 7 MB for the process |
| Memory with 1,000 Stations | 42 MB for the process, 37.5 MiB of the 96 MiB limit as Docker counts it |
| Connecting | 2.3 seconds; 472 bytes to the server and 270 back per Station |
| Traffic while idle | 2.1 KB a second to the server for all of them, nothing back. That is about 180 KB a day per Station |
| Processor while idle | about 1.3% of one |
| Connections lost | 0 |

Traffic is counted inside TCP, so packet headers, and TLS once there is a proxy, come on top. For messages this small they are larger
than the messages. The machine used an older Docker setup (cgroup v1), which leaves the kernel's network buffers out of the
container's memory. Not measured: many Stations all setting up calls at once, and runs longer than about a minute.
