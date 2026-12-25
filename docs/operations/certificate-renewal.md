# Certificate renewal

The certificate lasts 365 days. **Nothing warns you before it ends**, so put the date in your
calendar. `bash scripts/smoke-aws.sh` prints it.

1. Connect: `aws ssm start-session --target <server id>`
2. Run `sudo /opt/speedtest/renew-certificate.sh`
3. It says "the site uses the new certificate" and prints the new date. Note it.

Tests in progress continue. Visitors see the browser warning again. If the command fails, it
says whether the old certificate is still in use.

Replacing the server also makes a new certificate.
