# Measurements on AWS

Do these after the first deployment and after each new server image. **None has been done yet.**
They need your approval, because they cost traffic: about 35 GB, or 3 USD [assumption].

## Speed

Use a wired computer whose own connection is faster than 100 Mbit/s both ways. A test client
rented elsewhere is new cost and needs its own approval. Keep the normal limits on.

1. **Three short runs.** Download and upload for 30 seconds each, three times, without a 429.
   Target: 100 Mbit/s or more.
2. **One long run.** Download with 4 streams, about 200 Mbit/s, for 20 minutes. This shows whether the
   server slows down when its CPU or network credits run out. It moves up to 30 GB, which is
   below the 40 GB hourly stop. Start no other test in that hour.
3. Note the dashboard's "CPU credits left" before, during and after.

One 4-stream download, 100 MB for each stream:

```bash
for n in 1 2 3 4; do
  curl --insecure --silent --output /dev/null --write-out '%{speed_download}\n' \
    "https://<address>/backend/garbage.php?n=$n" &
done; wait
```

Add the four numbers, multiply by 8 and divide by 1,000,000 for Mbit/s. For the long run,
repeat it. The limit of 20 downloads a minute allows about 5 rounds a minute, and one round
takes about 17 seconds.

If the result is below 100 Mbit/s, first rule out your own connection. Then decide between a
larger server and accepting the result.

## Recovery and the automatic stop

| Test | How | Target |
|---|---|---|
| Restart | `aws ec2 reboot-instances --instance-ids <id>`, then time until the page answers | 5 minutes |
| Traffic stop | The [stop test](deployment.md#stop-test-before-you-share-the-address), before the address is shared | The server stops, the email arrives, then it serves again |

The budget stop is not proven until spending really reaches 50 USD.

## Write down

Place, connection speed, server type, limits, every result, and the credits, in
`docs/testing/results.md`.
