---
id: TS-1002
title: If you can't connect to your server
category: troubleshooting
type: troubleshooting
order: 2
summary: What to check, starting with the network, when the address looks right but the app can't reach the server.
keywords: [connection, server, error, network, DNS, port, reverse proxy, local network]
applies_to: Luma Music 1.0 (build 261116)
os: iOS 18.6, iPadOS 18.6
reviewed: 2026-12-07
status: published
popular: true
related: [cant-sign-in, supported-servers, add-a-server]
---

If the app can't reach your server, the library and playback stop. Most cases come from the address, the network, or the server's state.

## Before you begin

- Confirm the server is running.
- Open the server address in a browser on another device or computer. If it opens there, a network problem is less likely.
- These checks change no settings, so you can try them freely.

## Try these steps first

1. **Try the same network** — if the server is at home, connect over Wi-Fi.
2. **Try cellular** — if Wi-Fi fails and cellular works, check the router and local network settings.
3. **Recheck the address** — include `https://`, the port, and any path. If the server uses separate internal and external addresses, use the one that matches where you are.
4. **Reopen the app** — quit it completely and open it again.

## Checks by symptom

### "Server not found" or a timeout

- Check the domain name and that DNS resolves it.
- If the server uses a different port, include it in the address.
- Check that a firewall or router isn't blocking the port.

### It connects but doesn't respond

- A reverse proxy may be forwarding requests incorrectly. Check its configuration and subpath.
- The server may be overloaded or restarting.

### The server isn't visible on the local network

- Check that Luma Music is allowed local network access in iOS settings.
- If the router has client isolation on, devices can't talk to each other.
- **Nearby Servers** relies on local discovery; if it finds nothing, type the address.

### You use a VPN or security app

- Turn the VPN off and try again.
- Check that an ad blocker or security app isn't blocking the server's domain.

### A certificate error appears

- The certificate may be expired or not match the domain. Ask the server's administrator.
- Don't ignore certificate warnings on a network you don't trust.

## If it still doesn't work

- Check the server's access log for the app's request. If nothing appears, the request is blocked before the server.
- Update the server to the latest version.
- Follow [Report a problem to Luma Music Support](report-a-problem.md) and include the address format (without secrets), your network setup, and the exact error text.

## Learn more

- [About supported music servers](supported-servers.md)
- [If you can't sign in](cant-sign-in.md)
- [Report a problem to Luma Music Support](report-a-problem.md)
