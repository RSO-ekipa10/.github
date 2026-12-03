# **Chance**: večnajemniška oblačna platforma za zasebne binarne napovedne trge

Organizacija bi pogosto rada izvedela, kaj njeni člani zares mislijo o prihodnjih dogodkih, na primer ali bo projekt dokončan do marca. Ankete so za to slabo merilo, ker odgovor nikogar nič ne stane. Napovedni trg vprašanje spremeni v trgovanje: udeleženci kupujejo delnice DA ali NE po ceni od 0,01 do 0,99, ob razrešitvi vsaka zmagovalna delnica izplača 1,00 kredita, poražena pa nič, zato cena pove, kako verjeten se izid zdi skupini. Obstoječe platforme so javne ali temeljijo na kriptovalutah, zasebnih trgov znotraj organizacije pa ne ponujajo.

Chance je oblačna platforma za več najemnikov: vsaka organizacija (najemnik) ima svoje ločene trge, člane, kredite in skrbnike. Člani kredite polnijo in dvigujejo prek simuliranega plačilnega ponudnika. Skrbnik ustvari trg in ga financira z lastnimi krediti; z njimi avtomatski vzdrževalec trga (bot) v knjigi naročil drži limitna naročila na strani DA in NE, člani pa proti njim kupujejo s tržnimi naročili. Ko je trg razrešen, sistem zmagovalcem sam izplača dobitke, ustvarjalcu trga pa vrne, kar je botu ostalo. Krediti nimajo realne vrednosti.

Platforma je sestavljena iz sedmih mikrostoritev na Kubernetesu (Azure AKS), ki se sporazumevajo prek REST in dogodkov v posredniku sporočil. Z njo prikažemo ključne koncepte porazdeljenih sistemov: sage s kompenzacijo, dogodkovno komunikacijo, Event Sourcing in CQRS, idempotentnost, izolacijo najemnikov in odpornost na napake.

Projekt pri predmetu Računalniške storitve v oblaku, 2026.
