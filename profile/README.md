# **Chance**: večnajemniška oblačna platforma za zasebne binarne napovedne trge

Organizacija bi pogosto rada izvedela, kaj njeni člani zares mislijo o prihodnjih dogodkih, na primer ali bo projekt dokončan do marca. Ankete so za to slabo merilo, ker odgovor nikogar nič ne stane. Napovedni trg vprašanje spremeni v trgovanje: udeleženci kupujejo delnice DA ali NE po ceni od 0,01 do 0,99, ob razrešitvi vsaka zmagovalna delnica izplača 1,00 kredita, poražena pa nič, zato cena pove, kako verjeten se izid zdi skupini. Obstoječe platforme so javne ali temeljijo na kriptovalutah, zasebnih trgov znotraj organizacije pa ne ponujajo.

Chance je oblačna platforma za več najemnikov: vsaka organizacija (najemnik) ima svoje ločene trge, člane, kredite in skrbnike. Člani kredite polnijo in dvigujejo prek simuliranega plačilnega ponudnika. Skrbnik ustvari trg in ga financira z lastnimi krediti; z njimi avtomatski vzdrževalec trga (bot) v knjigi naročil drži limitna naročila na strani DA in NE, člani pa proti njim kupujejo s tržnimi naročili. Ko je trg razrešen, sistem zmagovalcem sam izplača dobitke, ustvarjalcu trga pa vrne, kar je botu ostalo. Krediti nimajo realne vrednosti.

Platforma je sestavljena iz sedmih mikrostoritev na Kubernetesu (Azure AKS), ki se sporazumevajo prek REST, gRPC in dogodkov v posredniku sporočil. Z njo prikažemo ključne koncepte porazdeljenih sistemov: sage s kompenzacijo, dogodkovno komunikacijo, Event Sourcing in CQRS, idempotentnost, izolacijo najemnikov in odpornost na napake.

## Kje začeti

- **Kako sistem deluje in zakaj tako:** [tehnična dokumentacija](https://github.com/RSO-ekipa10/documentation), začne se s [pregledom sistema](https://github.com/RSO-ekipa10/documentation/blob/main/porocilo/00-uvod.md).
- **Zagon na svojem računalniku:** [infrastructure/local](https://github.com/RSO-ekipa10/infrastructure/blob/main/local/README.md) postavi bazo, posrednika in Keycloak v Dockerju, storitve tečejo ob njih.
- **Namestitev v Azure:** [deployments](https://github.com/RSO-ekipa10/deployments#readme) (Argo CD), viri v oblaku pa so v [infrastructure](https://github.com/RSO-ekipa10/infrastructure#readme) (Terraform).
- **API-ji in dogodki:** v mapi `contracts/` vsake storitve, zahteve v `openapi.yaml`, dogodki v `asyncapi.yaml`.

## Repozitoriji

| Mikrostoritev | Za kaj skrbi |
|---|---|
| [tenants](https://github.com/RSO-ekipa10/tenants) | organizacije, člani, vloge in vabila |
| [payments](https://github.com/RSO-ekipa10/payments) | pologi in dvigi kreditov |
| [audit](https://github.com/RSO-ekipa10/audit) | revizijska sled, ki je ni mogoče neopazno spremeniti |
| [markets](https://github.com/RSO-ekipa10/markets) | trgi od osnutka do razrešitve |
| [trading](https://github.com/RSO-ekipa10/trading) | knjiga naročil, krediti in delnice |
| [market-data](https://github.com/RSO-ekipa10/market-data) | seznam trgov, cene in njihova zgodovina, vse samo za branje |
| [market-maker](https://github.com/RSO-ekipa10/market-maker) | bot, ki na trgu drži ponudbo |

| Ob njih | |
|---|---|
| [web](https://github.com/RSO-ekipa10/web) | spletni vmesnik (React) |
| [payment-provider](https://github.com/RSO-ekipa10/payment-provider) | simulirani plačilni ponudnik |
| [audit-export](https://github.com/RSO-ekipa10/audit-export) | izvoz revizijske sledi, funkcija v Azure |
| [identity](https://github.com/RSO-ekipa10/identity) | prijava in registracija (Keycloak) |
| [gateway](https://github.com/RSO-ekipa10/gateway) | edini javni vhod (Traefik) |
| [broker](https://github.com/RSO-ekipa10/broker) | posrednik sporočil (NATS JetStream) |
| [database](https://github.com/RSO-ekipa10/database) | PostgreSQL z ločeno bazo za vsako storitev |
| [observability](https://github.com/RSO-ekipa10/observability) | metrike, dnevniki in sledi (Prometheus, Loki, Tempo, Grafana) |
| [deployments](https://github.com/RSO-ekipa10/deployments) | kaj teče v gruči in v kateri različici |
| [infrastructure](https://github.com/RSO-ekipa10/infrastructure) | viri v Azure in lokalno razvojno okolje |
| [.github](https://github.com/RSO-ekipa10/.github) | skupni cevovod CI/CD |
| [documentation](https://github.com/RSO-ekipa10/documentation) | tehnična dokumentacija in poročilo |

Projekt pri predmetu Računalniške storitve v oblaku, 2026/27.
