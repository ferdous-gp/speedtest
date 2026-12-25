# Restart after an automatic stop

The server stops itself when it sends more than 40 GB in an hour or 100 GB in 24 hours, or
when the AWS account spends more than 50 USD in a month. You get an email.

1. **Find the cause.** In CloudWatch, open the dashboard `speedtest`, then look for the
   busiest addresses with Logs Insights on `/speedtest/site`:

   ```
   filter service = "nginx"
   | stats sum(bytes) / 1e9 as gigabytes by client_address
   | sort gigabytes desc
   | limit 20
   ```

2. **Decide.** If one address caused it, starting again will probably repeat it. If the
   budget caused it, check what else the account spends.
3. **Start:** `bash scripts/start-server.sh`, then type `start`. It shows the last 24 hours
   of traffic and first waits until the hourly alarm can work again, which can take an hour.
4. **Check:** `bash scripts/smoke-aws.sh`

After a daily stop, the daily alarm may not act again until the last 24 hours fall below
100 GB [assumption]. Until then only the hourly alarm protects you.

It is not known whether the budget stop acts a second time in the same month [assumption].
Test that, or keep the server off until the next month.
