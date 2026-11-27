# issue #5 已发布的评论（原文）

## 1. 2026-11-27T16:40:23Z
https://github.com/nginxui/plugin-dns01/issues/5#issuecomment-7223536359
Thanks for the pointers 鈥?(3) turned out to be the whole story, and I can now show it with measurements.

**3. Yes. My gateway redirects every port-53 query, UDP and TCP, to one local resolver 鈥?and that resolver is not authoritative for the zone.**

I reproduced it from a plain client on the same LAN with hand-built DNS packets: no plugin, no lego, no nginx-ui.

a) Queries addressed to hosts that cannot possibly run a resolver are still answered, in 2鈥? ms, over UDP and TCP:

```
udp 192.0.2.1:53     www.google.com A -> NOERROR,  2ms, 142.251.153.119
tcp 192.0.2.1:53     www.google.com A -> NOERROR,  6ms, 8 answers
udp 203.0.113.9:53   www.google.com A -> NOERROR,  2ms, 8 answers
tcp 203.0.113.9:53   www.google.com A -> NOERROR,  5ms, 8 answers
udp 198.51.100.7:53  www.google.com A -> NOERROR,  2ms, 8 answers
tcp 198.51.100.7:53  www.google.com A -> NOERROR,  6ms, 8 answers
```

(192.0.2.0/24, 203.0.113.0/24 and 198.51.100.0/24 are TEST-NET blocks; nothing listens on those addresses.)

b) Answers to a query addressed at the authoritative nameserver are not authoritative, and disagree with DoH for the same names:

```
@162.159.44.151  _acme-challenge.huanyv.top TXT -> NOERROR, AA=0, 0 answers, no SOA in authority
@162.159.44.151  huanyv.top NS                   -> NOERROR, AA=0, coen + kay        (AA should be 1)
@162.159.44.151  www.google.com A                -> NOERROR, 142.251.153.119         (an authority for huanyv.top answers REFUSED)
@162.159.44.151  nx-<random>.huanyv.top A        -> NXDOMAIN with the root SOA, or A 10.200.0.10, run to run

DoH (1.1.1.1 over HTTPS, port-53 rules cannot touch it):
  _acme-challenge.huanyv.top TXT -> NOERROR, NODATA, SOA coen.ns.cloudflare.com in authority, minimum 1800
  nx-<random>.huanyv.top A       -> 104.21.19.47, 172.67.185.58   (the zone's wildcard)
```

The gateway's resolver and the OpenWrt box's own resolver return the same answers as 1.1.1.1 and 8.8.8.8, in single-digit milliseconds, for every name I tried. `RD=0` and `RD=1` get the same reply, so `RecursionDesired` changes nothing here.

That is where the three messages in my log come from. `check/check.go` sends an `RD=0` TXT query to `coen.ns.cloudflare.com:53` and `kay.ns.cloudflare.com:53`; the packets never leave the LAN, the interceptor answers, and it has neither the fresh TXT nor the authority for the zone. Which upstream it happened to pick for that poll decides what the detail says: NXDOMAIN from coen, SERVFAIL from kay, or a UDP timeout. My `nslookup` during the wait came back with the record because that is the proxy's cache catching up, not proof that the packet reached Cloudflare. The NXDOMAIN replies carrying the root zone's SOA are the giveaway: a real NXDOMAIN for a name under `huanyv.top` carries the SOA of `huanyv.top`.

On (1) and (2): a fresh run's issuance log plus the `dns01:` server lines will follow, but `dig TXT 鈥?@kay.ns.cloudflare.com` cannot answer your question on this network 鈥?plain and `+tcp` both land on the interceptor, so it only tells you what the proxy returned.

Two things that would have saved me two days, if you think they are worth it:

1. When the reply to a query sent to a specific nameserver has `AA=0`, that is a different condition from "the record has not propagated": it means a forwarding resolver answered instead of the authority. Reporting it as its own detail line (e.g. `NS coen.ns.cloudflare.com:53 answered without AA, a forwarding resolver intercepted the query`) separates the network problem from a DNS vendor problem. Today both read as `did not return the expected TXT record`.
2. `checkNameservers` dials the nameserver by name, so the query path depends on the system resolver, and a UDP dial uses the first address the resolver returns 鈥?on a dual-stack name that is usually the AAAA, with no fallback. One of my polls died on `read udp [ipv6]->[鈥:53: i/o timeout` while the LAN resolvers answer A only. Resolving the nameserver names through `recursive_nameservers`, as 1.0.2 does for the zone lookup, plus an IPv4-first attempt with one retry, would remove both.

And a documentation line: on a LAN with a transparent DNS proxy the authoritative check cannot succeed, so the usable configuration is `disable_authoritative_ns_propagation` on and `check_recursive_ns_propagation` on. The per-certificate options already exist in the form; the troubleshooting section only covers plain DNS queries leaving the machine.

I will retest on 1.0.4 with the authoritative check off and post the issuance log with the `dns01:` lines.

## 2. 2026-11-27T17:06Z
https://github.com/nginxui/plugin-dns01/issues/5#issuecomment-7223953039
Follow-up with data from the box itself (OpenWrt 25.12.5 aarch64, NGINX UI 3.0.6, `com.nginxui.dns01` 1.0.1, `recursive_nameservers` empty).

**3. Yes 鈥?and it is not only traffic from other hosts. The router's own queries are intercepted as well.**

The resolver chain on the box:

```
/etc/resolv.conf          nameserver 127.0.0.1 / ::1
127.0.0.1:53              dnsmasq (pid 14478)
behind it                 OpenClash / mihomo: dns.enable true, enhanced-mode fake-ip,
                          fake-ip-range 198.18.0.1/16,
                          rule "DST-PORT,53,馃寪 DNS_Hijack",
                          tun.dns-hijack ["127.0.0.1:53"]
```

A query addressed at the authoritative IP itself is rewritten, so the destination does not matter:

```
$ nslookup example.com 162.159.44.151
Server:  162.159.44.151
Name:    example.com
Address: 198.18.1.141        <- a fake-ip from the proxy, not the real answer
```

**What the check actually sees.** I created a real record for the test (`_acme-challenge.huanyv.top`, TTL 60), queried it three ways from the box, then deleted it again:

```
DoH via 1.1.1.1 over HTTPS        -> TXT "dshprobe126609"
nslookup ... @162.159.44.151      -> TXT "dshprobe126609"
nslookup ... @172.64.32.125       -> TXT "dshprobe126609"
nslookup -type=txt ... @127.0.0.1 -> NOERROR, no answer
```

And the local resolver drops TXT for every name, so this is not about the record being fresh:

```
$ nslookup -type=txt google.com 127.0.0.1
Non-authoritative answer:                      <- nothing

$ nslookup -type=mx gmail.com 127.0.0.1
gmail.com  mail exchanger = 5 alt1.gmail-smtp-in.l.google.com     <- works
```

The nameserver names themselves resolve correctly (`coen.ns.cloudflare.com` -> `162.159.44.151`), so `checkNameservers` dials the right address; what it gets back depends on whether that packet escapes the hijack. When it does not, the poll is answered by a resolver upstream of the proxy that has not seen the new record, and the three messages in one run 鈥?`NXDOMAIN` from coen, `SERVFAIL` from kay, `read udp [ipv6]->[...]:53: i/o timeout` 鈥?are three upstreams answering the same loop.

That is also why my `nslookup` in a shell looked healthy while the plugin was stuck on the same box: different resolver, different cache.

Practical consequence here: with `recursive_nameservers` empty the recursive path can never confirm a TXT, and the authoritative path is a coin flip, so the certificate only issues with the propagation check turned off. Two suggestions, on top of the `AA=0` one from my previous message: say in the detail when a nameserver answer arrives without `AA`, and mention in the README that a LAN with fake-ip / DNS hijack needs both nameserver checks off (the plugin then reports `dns01.check` unsupported and NGINX UI waits a fixed time).

## 3. 2026-11-27T17:12Z
https://github.com/nginxui/plugin-dns01/issues/5#issuecomment-7224107430
Update: tried it on the same box, and the working configuration is the one from my previous message.

With `disable_authoritative_ns_propagation: true` (recursive check left off), NGINX UI 3.0.6 + plugin 1.0.1 issued `huanyv.top` + `*.huanyv.top` against Let's Encrypt production in about 75 seconds:

```
[success] [Nginx UI] Issued certificate successfully
  cert=/etc/nginx/ssl/huanyv.top_*.huanyv.top_EC256/fullchain.cer
  key =/etc/nginx/ssl/huanyv.top_*.huanyv.top_EC256/private.key

subject=CN=huanyv.top
issuer=C=US, O=Let's Encrypt, CN=YE2
notBefore=Nov 27 16:10:44 2026 GMT
notAfter=Feb 25 16:10:43 2027 GMT
X509v3 Subject Alternative Name: DNS:*.huanyv.top, DNS:huanyv.top
```

The server log lines you asked for:

```
01:08:01 plugin/hostapi.go:71 [plugin:com.nginxui.dns01] dns01: presenting _acme-challenge.huanyv.top. via cloudflare
01:08:01 cert/logger.go:73 AutoCert msg="dns01: preparing to solve the challenge." domain=*.huanyv.top
01:08:03 cert/logger.go:73 AutoCert msg="dns01: trying to solve the challenge." domain=*.huanyv.top
01:08:03 cert/logger.go:73 AutoCert msg="dns01: waiting for record propagation" timeout=2m0s interval=2s domain=*.huanyv.top
01:08:05 cert/logger.go:73 AutoCert level=WARN msg="dns01: no plugin can check the record propagation and the authoritative check is off, waiting for the propagation instead" provider=cloudflare wait=1m0s
01:09:14 cert/logger.go:73 AutoCert msg="The server validated our request." domain=*.huanyv.top
01:09:14 cert/logger.go:73 AutoCert msg="dns01: cleaning DNS-01 challenge." domain=*.huanyv.top
01:09:14 plugin/hostapi.go:71 [plugin:com.nginxui.dns01] dns01: cleaning up _acme-challenge.huanyv.top. via cloudflare
```

One caveat about reproducing the broken path: re-running with the authoritative check turned back on no longer exercises it at all 鈥?lego reuses the still-valid authorization for both identifiers and prints `Authorization is already valid; skipping the challenge.`, so the solver and its propagation check are skipped. Forcing a fresh challenge needs an identifier that has not been validated recently, and I did not want to add one to a live zone just to demonstrate it.

So the summary for this environment is: with fake-ip DNS in front of everything, the only reliable setting is both nameserver checks off. The plugin then reports `dns01.check` unsupported 鈥?visible above as the WARN line 鈥?and NGINX UI waits a fixed minute before asking the CA to validate. That is worth a line in the README next to the other troubleshooting entries, along with the `AA=0` hint from my first message.
