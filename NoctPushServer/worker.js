// NOCT BİLDİRİM SUNUCUSU (Cloudflare Worker, ücretsiz plan)
//
// Uygulama "şu kişiye haber ver" der; bu sunucu:
//   1) İsteği gönderenin gerçekten giriş yapmış bir Noct kullanıcısı olduğunu doğrular (Firebase kimlik jetonu)
//   2) İzni Firebase'den kontrol eder (ör. mesaj sadece arkadaşa, rezervasyon sadece mekân ekibine)
//   3) Bildirim metnini KENDİSİ oluşturur (uygulama metin gönderemez, kimse sahte bildirim atamaz)
//   4) Firebase Cloud Messaging ile gönderir (ücretsiz)
//
// Gerekli gizli değişken (Settings → Variables and Secrets → Secret):
//   FIREBASE_SERVICE_ACCOUNT = Firebase servis hesabı JSON dosyasının tamamı

const PROJECT_ID = "auraapp-75d0c";

const TEXT = {
  adminAddressChange:  { tr: (n, v) => ["Adres değişikliği isteği", `${v} · @${n}`], en: (n, v) => ["Address change request", `${v} · @${n}`] },
  supportFromNoct:     { tr: (t) => ["Noct ekibinden mesaj", t], en: (t) => ["Message from the Noct team", t] },
  supportToNoct:       { tr: (n, t) => [`${n} · destek`, t], en: (n, t) => [`${n} · support`, t] },
  newMessage:          { tr: "Yeni mesaj", en: "New message" },
  photo:               { tr: "📷 Fotoğraf", en: "📷 Photo" },
  friendRequest:       { tr: (n) => ["Yeni arkadaşlık isteği", `${n} seninle arkadaş olmak istiyor`],
                         en: (n) => ["New friend request", `${n} wants to be friends`] },
  friendAccepted:      { tr: (n) => ["Artık arkadaşsınız 🎉", `${n} isteğini kabul etti`],
                         en: (n) => ["You're friends now 🎉", `${n} accepted your request`] },
  planInvite:          { tr: (n, v) => ["Plana davet", `${n} seni ${v} planına çağırıyor`],
                         en: (n, v) => ["Plan invite", `${n} invited you to ${v}`] },
  reservation:         { tr: (n, v, x) => ["Yeni rezervasyon talebi", `${n} · ${x} kişi · ${v}`],
                         en: (n, v, x) => ["New reservation request", `${n} · ${x} people · ${v}`] },
  reservationAccepted: { tr: (v) => [v, "Rezervasyonun onaylandı ✓"], en: (v) => [v, "Your reservation is confirmed ✓"] },
  reservationDeclined: { tr: (v) => [v, "Rezervasyon talebin kabul edilemedi"], en: (v) => [v, "Your reservation request was declined"] },
  reservationMsgToGuest: { tr: (v, t) => [`💬 ${v}`, t], en: (v, t) => [`💬 ${v}`, t] },
  reservationMsgToVenue: { tr: (n, v, t) => [`💬 ${n} · ${v} rezervasyonu`, t], en: (n, v, t) => [`💬 ${n} · ${v} reservation`, t] },
  reservationCancelledByGuest: { tr: "Misafir rezervasyonu iptal etti", en: "The guest cancelled the reservation" },
  reservationMsgToGroup: { tr: (v, n, t) => [`💬 ${v} rezervasyonu`, `${n}: ${t}`], en: (v, n, t) => [`💬 ${v} reservation`, `${n}: ${t}`] },
  resInvite:           { tr: (n, v, w) => ["Rezervasyona eklendin", `${n} seni ${v} rezervasyonuna ekledi · ${w}`],
                         en: (n, v, w) => ["Added to a reservation", `${n} added you to ${v} · ${w}`] },
  announcement:        { tr: (src, t) => [`📣 ${src}`, t], en: (src, t) => [`📣 ${src}`, t] },
  planMessage:         { tr: (v, n, t) => [`💬 ${v} planı`, `${n}: ${t}`], en: (v, n, t) => [`💬 ${v} plan`, `${n}: ${t}`] },
  eventCancelled:      { tr: (e, v, r) => [`${e} iptal edildi`, r ? `${v} · ${r}` : v],
                         en: (e, v, r) => [`${e} was cancelled`, r ? `${v} · ${r}` : v] },
  gigRequest:          { tr: (n, e, v) => ["Yeni sanatçı talebi", `${n} · ${e} · ${v}`],
                         en: (n, e, v) => ["New artist request", `${n} · ${e} · ${v}`] },
  gigApproved:         { tr: (v, e) => [v, `"${e}" onaylandı 🎉`], en: (v, e) => [v, `"${e}" was approved 🎉`] },
  gigRejected:         { tr: (v, e) => [v, `"${e}" talebin kabul edilmedi`], en: (v, e) => [v, `"${e}" was declined`] },
  newFollower:         { tr: (n) => ["Yeni takipçi", `${n} seni takip etmeye başladı`],
                         en: (n) => ["New follower", `${n} started following you`] },
  adminCreatorClaim:   { tr: (n, x) => ["Yeni sanatçı başvurusu", `${x} · @${n}`], en: (n, x) => ["New artist application", `${x} · @${n}`] },
  adminVenueClaim:     { tr: (n, x) => ["Yeni mekân başvurusu", `${x} · @${n}`], en: (n, x) => ["New venue request", `${x} · @${n}`] },
  creatorApproved:     { tr: () => ["Sanatçı profilin onaylandı ✓", "Artık etkinlik önerebilir ve takipçi toplayabilirsin."],
                         en: () => ["Your artist profile is approved ✓", "You can now propose nights and get followers."] },
  creatorRejected:     { tr: () => ["Sanatçı başvurun", "Bu sefer onaylanmadı. Nedeni: Ayarlar → Noct'tan mesajlar"],
                         en: () => ["Your artist application", "It wasn't approved this time. See why in Settings → Messages from Noct"] },
  venueApproved:       { tr: (v) => [v, "Mekân yönetimin onaylandı ✓"], en: (v) => [v, "You can now manage this venue ✓"] },
  venueRejected:       { tr: (v) => [v, "Mekân başvurun onaylanmadı. Nedeni: Ayarlar → Noct'tan mesajlar"], en: (v) => [v, "Your venue request wasn't approved. See why in Settings → Messages from Noct"] },
  lineupInvite:        { tr: (v, e) => [`${v} seni kadroya ekledi`, `"${e}" · Kabul edersen sayfanda görünür`],
                         en: (v, e) => [`${v} added you to the lineup`, `"${e}" · Accept to show it on your page`] },
  gigWithdrawn:        { tr: (n, e) => [`${n} etkinlikten çekildi`, `"${e}" · Etkinliği güncellemen gerekebilir`],
                         en: (n, e) => [`${n} left the event`, `"${e}" · You may need to update the event`] },
  openToPlans:         { tr: (n) => [`${n} bu gece plana açık ✨`, "Bir plan kur, onu da çağır"],
                         en: (n) => [`${n} is open to plans tonight ✨`, "Make a plan and bring them along"] },
  adminFeature:        { tr: (t, d) => ["Öne çıkarma talebi", `${t} · ${d} gün`], en: (t, d) => ["Feature request", `${t} · ${d} days`] },
  featureApproved:     { tr: (t) => ["Öne çıkarıldı ✦", `${t} şimdi öne çıkanlarda`], en: (t) => ["You're featured ✦", `${t} is now featured`] },
  featureRejected:     { tr: (t) => ["Öne çıkarma talebi", `${t} için talep onaylanmadı`], en: (t) => ["Feature request", `Your request for ${t} wasn't approved`] },
  reservationCancelled:{ tr: (v) => [v, "Rezervasyonun iptal edildi"], en: (v) => [v, "Your reservation was cancelled"] },
  brandNews:           { tr: (b, t, k) => [`${b} · yeni işbirliği`, `${t} · ${k}`], en: (b, t, k) => [`${b} · new partnership`, `${t} · ${k}`] },
  seriesStop:          { tr: (a, s, c) => [`${a} geliyor: ${c} 🎤`, s], en: (a, s, c) => [`${a} is coming to ${c} 🎤`, s] },
  seriesStopCancelled: { tr: (s, v) => [`${s} · tarih iptal`, `${v} durağı iptal edildi`], en: (s, v) => [`${s} · date cancelled`, `The ${v} date was cancelled`] },
  repInvite:           { tr: (m) => ["Menajer daveti", `${m} seni temsil etmek istiyor · Stüdyo → Menajerler`],
                         en: (m) => ["Manager invite", `${m} wants to represent you · Studio → Managers`] },
  repAccepted:         { tr: (a) => ["Temsil kabul edildi ✓", `${a} artık temsil ettiğin sanatçılar arasında`],
                         en: (a) => ["Representation accepted ✓", `${a} is now on your roster`] },
  repRequest:          { tr: (a) => ["Menajerlik isteği", `${a} seni menajeri olarak eklemek istiyor · Stüdyo → Temsil edilen sanatçılar`],
                         en: (a) => ["Manager request", `${a} wants you as their manager · Studio → Represented artists`] },
  repRequestAccepted:  { tr: (m) => ["Menajerin kabul etti ✓", `${m} artık menajerin`], en: (m) => ["Your manager accepted ✓", `${m} is now your manager`] },
};

const noctWorker = {
  // Saatte bir (Cloudflare → Worker → Settings → Triggers → Cron: "0 * * * *")
  async scheduled(event, env, ctx) {
    ctx.waitUntil(hourlyCleanup(env).then((r) => console.log(JSON.stringify(r))).catch((e) => console.log("cleanup error: " + String((e && e.message) || e))));
    // Mekân dizini: hücre (cell) ve arama adı (nameLower) alanları + meta/venueIndex (uygulama bölgeye göre yükler)
    ctx.waitUntil(indexVenues(env).then((r) => console.log(JSON.stringify(r))).catch((e) => console.log("venue index error: " + String((e && e.message) || e))));
    // Her gece (Türkiye 03:00) canlılık seviyelerini hesapla
    if (new Date().getUTCHours() === 0) {
      ctx.waitUntil(computeHeat(env).then((r) => console.log(JSON.stringify(r))).catch((e) => console.log("heat error: " + String((e && e.message) || e))));
    }
  },

  // Web yönetim paneli (tarayıcı) de çağırabilsin diye CORS
  async fetch(request, env) {
    const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
                   "Access-Control-Allow-Headers": "Authorization, Content-Type", "Access-Control-Max-Age": "86400" };
    if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
    const r = await noctWorker._fetch(request, env);
    const h = new Headers(r.headers);
    for (const [k, v] of Object.entries(cors)) h.set(k, v);
    return new Response(r.body, { status: r.status, headers: h });
  },

  async _fetch(request, env) {
    if (request.method === "GET") {
      const u = new URL(request.url);
      if (u.searchParams.has("tile")) return placesTile(env, u.searchParams.get("tile"));
      return new Response("Noct push is running", { status: 200 });
    }
    if (request.method !== "POST") return new Response("Noct push is running", { status: 200 });
    try {
      const idToken = (request.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
      const claims = await verifyIdToken(idToken);
      const sender = claims.sub;
      const body = await request.json();
      const type = String(body.type || "");
      // Hız sınırı: kişi başına dakikada / saatte en fazla N istek (bildirim spam'i, sayaç ve maliyet istismarı)
      const limited = await rateLimited(env, sender, type);
      if (limited) return json({ error: "rate limited", retryAfter: limited }, 429);
      const to = Array.isArray(body.to) ? body.to.map(String).slice(0, 30) : [];
      const ref = body.ref && typeof body.ref === "object" ? body.ref : {};

      const sa = JSON.parse(env.FIREBASE_SERVICE_ACCOUNT);
      const tok = await accessToken(sa);
      const doc = (path) => getDoc(tok, path);

      const me = await doc(`users/${sender}`);
      if (!me) return json({ error: "no profile" }, 403);
      const name = me.username || "Noct";
      // Arkadaş listesi ayrı kayıtta (social/{uid}); sadece gereken bildirimlerde bir kez okunur
      let friendsCache = null;
      const myFriends = async () => (friendsCache ??= ((await doc(`social/${sender}`)) || {}).friends || []);
      const targets = []; // { uid, make(lang) → [title, body], link, thread, checkBlock }
      const topics = [];  // { name (dil eki hariç), make(lang), link, thread }
      const teamOf = (biz) => new Set([biz && biz.ownerId, ...((biz && biz.teamIds) || [])].filter(Boolean));

      switch (type) {
        case "message": {
          const uid = to[0];
          if (!uid || !(await myFriends()).includes(uid)) { console.log("message: not friends"); return json({ error: "not friends" }, 403); }
          // Alıcı bu sohbeti sessize aldıysa bildirim gitmez
          const chat = await doc(`chats/${[sender, uid].sort().join("_")}`);
          if (chat && chat.muted && chat.muted[uid] === true) return json({ sent: 0, muted: true });
          const p = String(ref.preview || "").slice(0, 100);
          targets.push({ uid, checkBlock: true, link: `noct://m/${sender}`, thread: `chat_${sender}`,
            make: (l) => [name, p === "📷" ? TEXT.photo[l] : (p || TEXT.newMessage[l])] });
          break;
        }
        case "friendRequest": {
          const uid = to[0];
          const u = uid && await doc(`social/${uid}`);
          if (!u || !(u.incomingRequests || []).includes(sender)) { console.log("friendRequest: no request found"); return json({ error: "no request" }, 403); }
          targets.push({ uid, checkBlock: true, link: `noct://u/${sender}`, make: (l) => TEXT.friendRequest[l](name) });
          break;
        }
        case "friendAccepted": {
          const uid = to[0];
          if (!uid || !(await myFriends()).includes(uid)) return json({ error: "not friends" }, 403);
          targets.push({ uid, link: `noct://u/${sender}`, make: (l) => TEXT.friendAccepted[l](name) });
          break;
        }
        case "planInvite": {
          const planId = String(ref.planId || "");
          const plan = planId && await doc(`plans/${planId}`);
          if (!plan || !(plan.attendees || []).includes(sender)) return json({ error: "not in plan" }, 403);
          const invited = plan.invited || [];
          for (const uid of to) {
            if (invited.includes(uid) && (await myFriends()).includes(uid)) {
              targets.push({ uid, link: `noct://p/${planId}`, thread: `plan_${planId}`,
                make: (l) => TEXT.planInvite[l](name, plan.venueName || "Noct") });
            }
          }
          break;
        }
        case "reservation": {
          const v = String(ref.venueId || ""), r = String(ref.resId || "");
          const res = v && r && await doc(`businesses/${v}/reservations/${r}`);
          if (!res || res.userId !== sender) return json({ error: "no reservation" }, 403);
          // Mekân istatistiği: rezervasyon başına bir kez, sadece yeni açılmışsa
          if (Date.now() - (Date.parse(res.createdAt || 0) || 0) < 10 * 60 * 1000) {
            try { await countOnce(tok, sender, `r|${r}`, [statWrite(v, okDay(ref.day), "reservations")]); }
            catch (e) { console.log("reservation stat error: " + String((e && e.message) || e)); }
          }
          const biz = await doc(`businesses/${v}`);
          for (const uid of teamOf(biz)) {
            targets.push({ uid, link: `noct://r/${v}/${r}`, thread: `res_${r}`,
              make: (l) => TEXT.reservation[l](name, res.venueName || "", res.partySize || 1) });
          }
          break;
        }
        case "reservationStatus": {
          const v = String(ref.venueId || ""), r = String(ref.resId || "");
          const res = v && r && await doc(`businesses/${v}/reservations/${r}`);
          const biz = v && await doc(`businesses/${v}`);
          if (!res || !teamOf(biz).has(sender)) return json({ error: "not team" }, 403);
          const key = { accepted: "reservationAccepted", declined: "reservationDeclined", cancelled: "reservationCancelled" }[res.status];
          if (!key) return json({ sent: 0 });
          for (const uid of [res.userId, ...(res.guestIds || [])].slice(0, 30)) {
            targets.push({ uid, link: `noct://r/${v}/${r}`, thread: `res_${r}`, make: (l) => TEXT[key][l](res.venueName || (biz && biz.name) || "Noct") });
          }
          break;
        }
        case "reservationMsg": {
          // Rezervasyon sohbeti: misafir yazdıysa mekân ekibine, ekip yazdıysa misafire
          const v = String(ref.venueId || ""), r = String(ref.resId || "");
          const res = v && r && await doc(`businesses/${v}/reservations/${r}`);
          const biz = v && await doc(`businesses/${v}`);
          if (!res || !biz) return json({ error: "no reservation" }, 404);
          const team = teamOf(biz);
          const group = [res.userId, ...(res.guestIds || [])].filter(Boolean).slice(0, 30);
          const guest = group.includes(sender);
          if (!guest && !team.has(sender)) return json({ error: "not allowed" }, 403);
          if (res.lastSenderId !== sender) return json({ sent: 0 });
          const raw = String(res.lastPreview || "");
          const venueName = res.venueName || biz.name || "Noct";
          const link = `noct://r/${v}/${r}`, thread = `res_${r}`;
          if (guest) {
            const who = res.userId === sender ? (res.contactName || name) : name;
            const txt = (l) => raw === "#status:cancelled" ? TEXT.reservationCancelledByGuest[l] : raw.slice(0, 100);
            for (const uid of team) {
              if (uid === sender) continue;
              targets.push({ uid, link, thread, make: (l) => TEXT.reservationMsgToVenue[l](who, venueName, txt(l)) });
            }
            // Birlikte gelen arkadaşlar da görsün
            for (const uid of group) {
              if (uid === sender || team.has(uid)) continue;
              targets.push({ uid, link, thread, make: (l) => TEXT.reservationMsgToGroup[l](venueName, name, txt(l)) });
            }
          } else if (!raw.startsWith("#status:")) {
            for (const uid of group) {
              targets.push({ uid, link, thread, make: (l) => TEXT.reservationMsgToGuest[l](venueName, raw.slice(0, 100)) });
            }
          }
          break;
        }
        case "resInvite": {
          const v = String(ref.venueId || ""), r = String(ref.resId || "");
          const res = v && r && await doc(`businesses/${v}/reservations/${r}`);
          if (!res || res.userId !== sender) return json({ error: "not owner" }, 403);
          const guests = res.guestIds || [];
          const when = new Date(Date.parse(res.date || 0));
          for (const uid of to.slice(0, 29)) {
            if (!guests.includes(uid) || !(await myFriends()).includes(uid)) continue;
            targets.push({ uid, link: `noct://r/${v}/${r}`, thread: `res_${r}`,
              make: (l) => TEXT.resInvite[l](name, res.venueName || "Noct",
                when.toLocaleString(l === "tr" ? "tr-TR" : "en-GB", { weekday: "short", hour: "2-digit", minute: "2-digit", timeZone: "Europe/Istanbul" })) });
          }
          break;
        }
        case "announcement": {
          const col = ref.col === "creators" ? "creators" : "businesses";
          const id = String(ref.id || ""), day = String(ref.day || "");
          const a = id && day && await doc(`${col}/${id}/announcements/${day}`);
          if (!a || a.authorId !== sender) return json({ error: "no announcement" }, 403);
          if (Date.now() - Date.parse(a.createdAt || 0) > 15 * 60 * 1000) return json({ error: "too old" }, 403);
          const link = a.eventVenueId && a.eventId ? `noct://e/${a.eventVenueId}/${a.eventId}`
                     : (col === "creators" ? `noct://c/${id}` : `noct://v/${id}`);
          topics.push({ name: `${col === "creators" ? "c" : "v"}_${id}`, link, thread: `ann_${id}`,
            make: (l) => TEXT.announcement[l](a.sourceName || "Noct", String(a.text || "").slice(0, 160)) });
          break;
        }
        case "planMessage": {
          const planId = String(ref.planId || "");
          const plan = planId && await doc(`plans/${planId}`);
          if (!plan || !(plan.attendees || []).includes(sender)) return json({ error: "not in plan" }, 403);
          const p = String(ref.preview || "").slice(0, 100);
          for (const uid of (plan.attendees || []).slice(0, 16)) {
            targets.push({ uid, link: `noct://p/${planId}`, thread: `plan_${planId}`,
              make: (l) => TEXT.planMessage[l](plan.venueName || "Noct", name, p) });
          }
          break;
        }
        case "eventCancelled": {
          const v = String(ref.venueId || ""), occ = String(ref.occ || "");
          const eventId = occ.split("@")[0];
          const biz = v && await doc(`businesses/${v}`);
          if (!biz || !teamOf(biz).has(sender)) return json({ error: "not team" }, 403);
          const ev = (biz.events || []).find((e) => String(e.id || "").toLowerCase() === eventId.toLowerCase());
          if (!ev || ev.isCancelled !== true) return json({ error: "not cancelled" }, 403);
          topics.push({ name: `e_${v}|${occ}`, link: `noct://e/${v}/${eventId}`, thread: `ev_${v}`,
            make: (l) => TEXT.eventCancelled[l](ev.title || "Event", biz.name || "", String(ev.cancelReason || "").slice(0, 120)) });
          break;
        }
        case "gigRequest": {
          const v = String(ref.venueId || ""), g = String(ref.gigId || "");
          const gig = v && g && await doc(`businesses/${v}/gigRequests/${g}`);
          if (!gig || gig.ownerId !== sender || gig.status !== "pending") return json({ error: "no request" }, 403);
          const biz = await doc(`businesses/${v}`);
          // Mekânın ekibi varsa (sahiplenilmiş kamuya açık alan dahil) onlara; yoksa adminlere
          const toAdmins = teamOf(biz).size === 0;
          const reviewers = toAdmins ? new Set(await listIds(tok, "admins")) : teamOf(biz);
          for (const uid of reviewers) {
            targets.push({ uid, link: toAdmins ? "" : `noct://v/${v}`, thread: `gig_${v}`,
              make: (l) => TEXT.gigRequest[l](gig.creatorName || name, gig.title || "", gig.venueName || "") });
          }
          break;
        }
        case "gigStatus": {
          const v = String(ref.venueId || ""), g = String(ref.gigId || "");
          const gig = v && g && await doc(`businesses/${v}/gigRequests/${g}`);
          const biz = v && await doc(`businesses/${v}`);
          if (!gig || !(teamOf(biz).has(sender) || await doc(`admins/${sender}`))) return json({ error: "not team" }, 403);
          const key = { approved: "gigApproved", rejected: "gigRejected" }[gig.status];
          if (!key) return json({ sent: 0 });
          targets.push({ uid: gig.ownerId, link: `noct://v/${v}`,
            make: (l) => TEXT[key][l](gig.venueName || (biz && biz.name) || "Noct", gig.title || "") });
          break;
        }
        case "newFollower": {
          const c = String(ref.creatorId || "");
          if (!c || !(me.followingCreators || []).includes(c)) return json({ error: "not following" }, 403);
          const cr = await doc(`creators/${c}`);
          if (!cr || !cr.ownerId) return json({ sent: 0 });
          targets.push({ uid: cr.ownerId, checkBlock: true, link: `noct://u/${sender}`, thread: "followers",
            make: (l) => TEXT.newFollower[l](name) });
          break;
        }
        case "adminAddressChange": {
          const id = String(ref.id || "");
          const c = id && await doc(`venueChanges/${id}`);
          if (!c || c.userId !== sender || c.status !== "pending") return json({ error: "no request" }, 403);
          for (const uid of await listIds(tok, "admins")) {
            targets.push({ uid, link: "", thread: "admin", make: (l) => TEXT.adminAddressChange[l](name, c.venueName || "") });
          }
          break;
        }
        case "supportMessage": {
          // Noct ekibi (admin) → kullanıcı
          if (!(await doc(`admins/${sender}`))) return json({ error: "not admin" }, 403);
          const uid = String(ref.uid || "");
          const th = uid && await doc(`support/${uid}`);
          if (!th) return json({ error: "no thread" }, 404);
          const t = String(th.lastText || "").slice(0, 120);
          targets.push({ uid, link: "", thread: "noct_support", make: (l) => TEXT.supportFromNoct[l](t) });
          break;
        }
        case "supportToNoct": {
          // Kullanıcı → Noct ekibi (tüm adminler)
          const th = await doc(`support/${sender}`);
          if (!th || th.lastFrom !== "user") return json({ sent: 0 });
          const t = String(th.lastText || "").slice(0, 120);
          for (const uid of await listIds(tok, "admins")) {
            targets.push({ uid, link: "", thread: "admin", make: (l) => TEXT.supportToNoct[l](name, t) });
          }
          break;
        }
        case "adminClaim": {
          const col = ref.col === "venueClaims" ? "venueClaims" : "creatorClaims";
          const id = String(ref.id || "");
          const c = id && await doc(`${col}/${id}`);
          if (!c || c.userId !== sender || c.status !== "pending") return json({ error: "no claim" }, 403);
          for (const uid of await listIds(tok, "admins")) {
            targets.push({ uid, link: "", thread: "admin",
              make: (l) => col === "venueClaims"
                ? TEXT.adminVenueClaim[l](name, c.venueName || "")
                : TEXT.adminCreatorClaim[l](name, c.name || "") });
          }
          break;
        }
        case "featureRequest": {
          const id = String(ref.id || "");
          const c = id && await doc(`featureRequests/${id}`);
          if (!c || c.requesterId !== sender || c.status !== "pending") return json({ error: "no request" }, 403);
          for (const uid of await listIds(tok, "admins")) {
            targets.push({ uid, link: "", thread: "admin", make: (l) => TEXT.adminFeature[l](c.title || "", Number(c.days) || 1) });
          }
          break;
        }
        case "featureResult": {
          const id = String(ref.id || "");
          if (!(await doc(`admins/${sender}`))) return json({ error: "not admin" }, 403);
          const c = id && await doc(`featureRequests/${id}`);
          if (!c || (c.status !== "approved" && c.status !== "rejected")) return json({ sent: 0 });
          targets.push({ uid: c.requesterId, link: "", make: (l) => TEXT[c.status === "approved" ? "featureApproved" : "featureRejected"][l](c.title || "") });
          break;
        }
        case "claimResult": {
          const col = ref.col === "venueClaims" ? "venueClaims" : "creatorClaims";
          const id = String(ref.id || "");
          if (!(await doc(`admins/${sender}`))) return json({ error: "not admin" }, 403);
          const c = id && await doc(`${col}/${id}`);
          if (!c) return json({ error: "no claim" }, 404);
          const ok = c.status === "approved";
          if (!ok && c.status !== "rejected") return json({ sent: 0 });
          const link = col === "venueClaims" ? (c.venueId ? `noct://v/${c.venueId}` : "") : `noct://u/${c.userId}`;
          targets.push({ uid: c.userId, link,
            make: (l) => col === "venueClaims"
              ? TEXT[ok ? "venueApproved" : "venueRejected"][l](c.venueName || "Noct")
              : TEXT[ok ? "creatorApproved" : "creatorRejected"][l]() });
          break;
        }
        case "lineupInvite": {
          const v = String(ref.venueId || ""), eid = String(ref.eventId || "").toUpperCase(), cid = String(ref.creatorId || "");
          const biz = v && await doc(`businesses/${v}`);
          if (!biz || !(teamOf(biz).has(sender) || await doc(`admins/${sender}`))) return json({ error: "not venue team" }, 403);
          const ev = (biz.events || []).find((x) => String(x.id || "").toUpperCase() === eid);
          if (!ev || !(ev.artistIds || []).includes(cid)) return json({ error: "not in lineup" }, 403);
          const cr = await doc(`creators/${cid}`);
          if (cr && cr.ownerId) {
            targets.push({ uid: cr.ownerId, link: `noct://e/${v}/${ref.eventId}`, thread: `lineup_${v}`,
              make: (l) => TEXT.lineupInvite[l](biz.name || "Noct", ev.title || "") });
          }
          break;
        }
        case "gigWithdrawn": {
          const v = String(ref.venueId || ""), eid = String(ref.eventId || ""), cid = String(ref.creatorId || "");
          const cr = cid && await doc(`creators/${cid}`);
          if (!cr || cr.ownerId !== sender || !(cr.declinedGigs || []).includes(`${v}#${eid}`)) return json({ error: "not withdrawn" }, 403);
          const biz = await doc(`businesses/${v}`);
          const ev = ((biz && biz.events) || []).find((x) => String(x.id || "").toUpperCase() === eid.toUpperCase());
          if (!ev) return json({ error: "no event" }, 403);
          const team = teamOf(biz).size ? teamOf(biz) : new Set(await listIds(tok, "admins"));
          for (const uid of team) {
            targets.push({ uid, link: `noct://v/${v}`, thread: `gig_${v}`, make: (l) => TEXT.gigWithdrawn[l](cr.name || name, ev.title || "") });
          }
          break;
        }
        case "openToPlans": {
          // Sadece az önce "Plana açığım" dediyse; en fazla 20 arkadaş (ücretsiz plan sınırı)
          // Bu gecenin durumu uygulamada özel kayda (private/state) yazılıyor
          const st = (await doc(`users/${sender}/private/state`)) || {};
          const at = st.tonightStatusAt ? Date.parse(st.tonightStatusAt) : 0;
          if (st.tonightStatus !== "plans" || Date.now() - at > 15 * 60 * 1000) return json({ error: "not open to plans" }, 403);
          for (const uid of to.slice(0, 20)) {
            if ((await myFriends()).includes(uid)) {
              targets.push({ uid, link: `noct://m/${sender}`, thread: `open_${sender}`, make: (l) => TEXT.openToPlans[l](name) });
            }
          }
          break;
        }
        case "placesTile": {
          // Sunucu OpenStreetMap'e ulaşamadığında: telefonun doğrudan aldığı kareyi ortak depoya koy.
          // Sadece giriş yapmış kullanıcı, sadece boş kareye, sadece kurallara uyan veri.
          if (!env.PLACES) return json({ ok: false });
          const t = tileKey(ref.tile);
          if (!t) return json({ error: "bad tile" }, 400);
          if (await env.PLACES.get(t.key)) return json({ ok: true, existed: true });
          const els = Array.isArray(body.elements) ? body.elements : null;
          if (!els || els.length > 600) return json({ error: "bad data" }, 400);
          const clean = [];
          for (const e of els) {
            if (!e || !["node", "way", "relation"].includes(e.type) || !Number.isInteger(e.id)) return json({ error: "bad data" }, 400);
            const la = e.lat ?? (e.center && e.center.lat), lo = e.lon ?? (e.center && e.center.lon);
            if (typeof la !== "number" || typeof lo !== "number" || la < t.la - 0.02 || la > t.la + 0.12 || lo < t.lo - 0.02 || lo > t.lo + 0.12) return json({ error: "bad data" }, 400);
            const tags = {};
            for (const k in (e.tags || {})) { const v = e.tags[k]; if (typeof v === "string" && v.length < 300 && k.length < 60) tags[k] = v; }
            if (!osmType(tags) || !tags.name) continue;
            clean.push({ type: e.type, id: e.id, lat: la, lon: lo, tags });
          }
          await env.PLACES.put(t.key, JSON.stringify({ elements: clean, source: "app" }), { expirationTtl: 7 * 86400 });
          return json({ ok: true, stored: clean.length });
        }
        case "ensurePlace": {
          // Haritadaki OpenStreetMap yerini (stadyum, tiyatro, meydan...) Noct'a kaydet: biri etkinlik önerirken.
          // Uygulamanın gönderdiği bilgiye güvenilmez: yer OSM'den kimliğiyle tekrar okunur.
          const id = String(ref.osm || "");
          const m = id.match(/^osm_([nwr])_(\d{1,15})$/);
          if (!m) return json({ error: "bad place" }, 400);
          if (await doc(`businesses/${id}`)) return json({ ok: true, id, existed: true });
          const kind = { n: "node", w: "way", r: "relation" }[m[1]];
          const el = await osmElement(kind, m[2]);
          const t = el && el.tags;
          const ptype = t && osmType(t);
          if (!ptype || !t.name) return json({ error: "This place can't be used." }, 403);
          const lat = el.lat ?? (el.center && el.center.lat), lon = el.lon ?? (el.center && el.center.lon);
          if (typeof lat !== "number" || typeof lon !== "number") return json({ error: "no location" }, 403);
          const addr = [[t["addr:street"], t["addr:housenumber"]].filter(Boolean).join(" "), t["addr:district"], t["addr:city"]].filter(Boolean).join(", ");
          const fields = {
            id: { stringValue: id }, ownerId: { stringValue: "" }, uniqueMapId: { stringValue: id },
            name: { stringValue: String(t["name:tr"] || t.name).slice(0, 120) }, type: { stringValue: ptype },
            tags: { arrayValue: { values: [{ stringValue: ptype }] } }, instagram: { stringValue: "" },
            coordinateLat: { doubleValue: lat }, coordinateLon: { doubleValue: lon },
            logoBase64: { stringValue: "" }, description: { stringValue: "" }, musicStyle: { stringValue: "" },
            events: { arrayValue: {} }, noctScore: { integerValue: "0" }, visitors: { integerValue: "0" },
            isPublic: { booleanValue: true }, osmRef: { stringValue: id },
            details: { mapValue: { fields: {
              address: { stringValue: addr.slice(0, 200) },
              website: { stringValue: String(t.website || t["contact:website"] || "").slice(0, 200) },
              phone: { stringValue: String(t.phone || t["contact:phone"] || "").slice(0, 40) },
            } } },
          };
          if (t.wikidata && /^Q\d+$/.test(t.wikidata)) fields.wikidata = { stringValue: t.wikidata };
          await commitWrites(tok, [{ update: { name: `projects/${PROJECT_ID}/databases/(default)/documents/businesses/${id}`, fields }, currentDocument: { exists: false } }]);
          return json({ ok: true, id });
        }
        case "checkIn": {
          // Check-in sunucuda doğrulanır: konum mekâna yakın mı, çok sık mı, hesap askıda mı. Sayaçlar bir kez artar.
          return json(await serverCheckIn(tok, sender, ref));
        }
        case "stat": {
          // Mekân görüntülenmesi, bilet tıklaması, duyuru görüntülenmesi, marka istatistiği: kişi başına tekil sayım
          return json(await serverStat(tok, sender, ref));
        }
        case "follow": {
          // Mekân / sanatçı takipçi sayısı: takip edenler sayılarak yeniden yazılır (şişirilemez)
          return json(await serverFollow(tok, sender, ref));
        }
        case "rsvp": {
          // "Gidiyorum / ilgileniyorum" sayacı sunucuda: kişinin kendi kaydına bakılır, kişi başına etkinlik başına bir kez sayılır
          return json(await serverRsvp(tok, sender, ref));
        }
        case "checkOut": {
          return json(await serverCheckOut(tok, sender, String(ref.venueId || "")));
        }
        case "forgetActivity": {
          // Hesap silinirken: sunucudaki check-in kaydı (son konum dahil) silinir
          const a = await doc(`activity/${sender}`);
          if (a && a.activeVenueId) await serverCheckOut(tok, sender, "");
          await deleteDoc(tok, `activity/${sender}`);
          return json({ ok: true });
        }
        case "contactSync": {
          // Kendi kodlarımı sunucu üretir: doğrulanmış e-posta (kimlik jetonundan) + profildeki telefon
          return json(await contactSync(env, tok, sender, claims));
        }
        case "contactMatch": {
          // Rehberdeki kodlar (istemcide SHA-256) → Noct kullanıcıları. Günlük kota ile sınırlı.
          return json(await contactMatch(env, tok, sender, ref));
        }
        case "contactForget": {
          return json(await contactForget(tok, sender));
        }
        case "rhythmShare": {
          // Profildeki "son 90 gün" sayıları: sunucu kişinin kendi katılım kaydından hesaplar ve profil kartına yazar
          return json(await rhythmShare(tok, sender, ref.on === true));
        }
        case "memberNo": {
          // Kayıt sırasına göre kalıcı üye numarası (Noct Pass barkodu)
          let res = null;
          for (let i = 0; i < 4; i++) {
            try { res = await assignMemberNo(tok, sender); break; }
            catch (e) { if (!isConflict(e) || i === 3) throw e; }
          }
          return json(res);
        }
        case "migrateHistory": {
          // Eski hesap: herkese açık kayıttaki gece geçmişini özel kayda taşı (bir kez)
          return json(await migrateHistory(tok, sender, me));
        }
        case "cleanup": {
          // Admin panelinden elle çalıştırma (sadece admin)
          if (!(await doc(`admins/${sender}`))) return json({ error: "admins only" }, 403);
          const r = /** @type {any} */ (await hourlyCleanup(env));
          try { r.heat = await computeHeat(env); } catch (e) { r.heatError = String((e && e.message) || e); }
          try { r.venueIndex = await indexVenues(env); } catch (e) { r.venueIndexError = String((e && e.message) || e); }
          return json(r);
        }
        case "brandTeam": {
          let res = null;
          for (let i = 0; i < 3; i++) {
            try { res = await brandTeam(tok, sender, ref); break; }
            catch (e) { if (!isConflict(e) || i === 2) throw e; }
          }
          if (res.error) return json({ error: res.error });
          for (const p of res.push || []) targets.push(p);
          break;
        }
        case "brandLinkRequest":
        case "brandLinkRespond":
        case "brandLinkShare":
        case "brandLinkEnd": {
          const fn = { brandLinkRequest, brandLinkRespond, brandLinkEnd, brandLinkShare }[type];
          let res = null;
          for (let i = 0; i < 3; i++) {
            try { res = await fn(tok, sender, ref); break; }
            catch (e) { if (!isConflict(e) || i === 2) throw e; }
          }
          if (res.error) return json({ error: res.error });
          for (const p of res.push || []) targets.push(p);
          if (res.topic) topics.push(res.topic);
          break;
        }
        case "seriesStop": {
          // Mekân bir seri durağını onayladı → sanatçının takipçilerine "X şehrine geliyor"
          const sid = String(ref.seriesId || ""), st = String(ref.stopId || "");
          const s = sid && await doc(`series/${sid}`);
          const stop = st && await doc(`series/${sid}/stops/${st}`);
          if (!s || !stop || stop.status !== "confirmed") return json({ error: "no stop" }, 403);
          const biz = stop.venueId && await doc(`businesses/${stop.venueId}`);
          if (!(rankOf(biz, sender) >= 2 || await doc(`admins/${sender}`))) return json({ error: "not team" }, 403);
          if (s.status !== "published") return json({ sent: 0 });
          const c = await doc(`creators/${s.ownerCreatorId}`);
          const city = String(stop.city || (biz && biz.province) || stop.venueName || "");
          topics.push({ name: `c_${s.ownerCreatorId}`, link: `noct://c/${s.ownerCreatorId}`, thread: `series_${sid}`,
            make: (l) => TEXT.seriesStop[l]((c && c.name) || s.ownerName || "Noct", `${s.title || ""} · ${stop.venueName || ""}`, city) });
          break;
        }
        case "seriesStopCancelled": {
          const sid = String(ref.seriesId || ""), st = String(ref.stopId || "");
          const s = sid && await doc(`series/${sid}`);
          const stop = st && await doc(`series/${sid}/stops/${st}`);
          if (!s || !stop || stop.status !== "cancelled" || !stop.venueId) return json({ error: "no stop" }, 403);
          const c = await doc(`creators/${s.ownerCreatorId}`);
          if (!(rankOf(c, sender) >= 2 || (((c && c.delegates) || {}).series || []).includes(sender))) return json({ error: "not owner" }, 403);
          const biz = await doc(`businesses/${stop.venueId}`);
          for (const uid of teamOf(biz)) {
            targets.push({ uid, link: `noct://v/${stop.venueId}`, thread: `gig_${stop.venueId}`,
              make: (l) => TEXT.seriesStopCancelled[l](s.title || "", stop.venueName || "") });
          }
          break;
        }
        case "repInvite": {
          const a = String(ref.artistId || ""), m = String(ref.managerId || "");
          const rep = a && m && await doc(`creators/${a}/reps/${m}`);
          const mc = m && await doc(`creators/${m}`);
          if (!rep || rep.status !== "invited" || rankOf(mc, sender) < 3) return json({ error: "no invite" }, 403);
          const ac = await doc(`creators/${a}`);
          if (ac && ac.ownerId) targets.push({ uid: ac.ownerId, checkBlock: true, link: "", thread: "reps", make: (l) => TEXT.repInvite[l](mc.name || name) });
          break;
        }
        case "repAccepted": {
          // Sanatçı menajerin davetini kabul etti YA DA menajer sanatçının isteğini kabul etti
          const a = String(ref.artistId || ""), m = String(ref.managerId || "");
          const rep = a && m && await doc(`creators/${a}/reps/${m}`);
          const ac = a && await doc(`creators/${a}`);
          const mc = m && await doc(`creators/${m}`);
          if (!rep || rep.status !== "active" || !ac || !mc) return json({ error: "no rep" }, 403);
          const byArtist = ac.ownerId === sender, byManager = rankOf(mc, sender) >= 3;
          if (!byArtist && !byManager) return json({ error: "no rep" }, 403);
          await syncDelegates(tok, a);
          if (byArtist) {
            for (const uid of new Set([mc.ownerId, ...(mc.teamIds || [])].filter(Boolean))) {
              targets.push({ uid, link: `noct://c/${a}`, thread: "reps", make: (l) => TEXT.repAccepted[l](ac.name || name) });
            }
          } else if (ac.ownerId) {
            targets.push({ uid: ac.ownerId, link: `noct://c/${m}`, thread: "reps", make: (l) => TEXT.repRequestAccepted[l](mc.name || name) });
          }
          break;
        }
        case "repRequest": {
          // Sanatçı menajerini ekledi → menajerin listesine düşer, menajere haber gider
          const a = String(ref.artistId || ""), m = String(ref.managerId || "");
          const rep = a && m && await doc(`creators/${a}/reps/${m}`);
          const ac = a && await doc(`creators/${a}`);
          const mc = m && await doc(`creators/${m}`);
          if (!rep || rep.status !== "requested" || !ac || ac.ownerId !== sender || !mc || mc.kind !== "manager") return json({ error: "no request" }, 403);
          await commitWrites(tok, [{ transform: { document: docName(`creators/${m}`),
            fieldTransforms: [{ fieldPath: "repInvites", appendMissingElements: { values: [{ stringValue: a }] } }] } }]);
          for (const uid of new Set([mc.ownerId, ...(mc.teamIds || [])].filter(Boolean))) {
            targets.push({ uid, checkBlock: true, link: "", thread: "reps", make: (l) => TEXT.repRequest[l](ac.name || name) });
          }
          break;
        }
        case "repSync": {
          // Aktif temsillerden "kim neyi yapabilir" listesini yeniden yaz (sanatçı, menajer ya da admin)
          const a = String(ref.artistId || "");
          const ac = a && await doc(`creators/${a}`);
          if (!ac) return json({ error: "no artist" }, 404);
          let ok = ac.ownerId === sender || !!(await doc(`admins/${sender}`));
          if (!ok) {
            for (const r of await listSub(tok, `creators/${a}`, "reps")) {
              if (rankOf(await doc(`creators/${r.id}`), sender) >= 3) { ok = true; break; }
            }
          }
          if (!ok) return json({ error: "not allowed" }, 403);
          return json({ ok: true, delegates: await syncDelegates(tok, a) });
        }
        case "test": {
          targets.push({ uid: sender, link: "", self: true,
            make: (l) => ["Noct", l === "tr" ? "Bildirimler çalışıyor 🎉" : "Notifications work 🎉"] });
          break;
        }
        default:
          return json({ error: "unknown type" }, 400);
      }

      let sent = 0;
      const notes = [];
      for (const t of targets) {
        if (!t.uid || (t.uid === sender && !t.self)) continue;
        const pt = await doc(`pushTokens/${t.uid}`);
        if (!pt || !pt.token) { notes.push(`${t.uid}: no device token`); continue; }
        if (t.checkBlock) {
          if (await doc(`blocks/${t.uid}_${sender}`)) { notes.push(`${t.uid}: blocked`); continue; }
        }
        const lang = pt.lang === "tr" ? "tr" : "en";
        const [title, text] = t.make(lang);
        const r = await sendFCM(tok, { token: pt.token }, title, text, t.link, t.thread);
        if (r === "unregistered") { notes.push(`${t.uid}: token expired`); await deleteDoc(tok, `pushTokens/${t.uid}`); }
        else if (r === true) sent++;
        else notes.push(`${t.uid}: FCM ${r}`);
      }
      // Konular (duyuru, etkinlik iptali): takipçi sayısından bağımsız, dil başına tek gönderim
      for (const t of topics) {
        for (const lang of ["tr", "en"]) {
          const [title, text] = t.make(lang);
          const r = await sendFCM(tok, { topic: topicName(`${t.name}_${lang}`) }, title, text, t.link, t.thread);
          if (r === true) sent++; else notes.push(`topic ${lang}: FCM ${r}`);
        }
      }
      console.log(JSON.stringify({ type, sender, targets: targets.length, topics: topics.length, sent, notes }));
      // Ayrıntılar (engellenmiş, jetonu yok…) sadece sunucu kaydında kalır: gönderen kişi kimin onu engellediğini öğrenemesin
      return json({ sent });
    } catch (e) {
      console.log("error: " + String((e && e.message) || e));
      return json({ error: String((e && e.message) || e) }, 400);
    }
  },
};
export default noctWorker;

// ---------- SAATLİK TEMİZLİK ----------
// 1) 3 saattir sinyal vermeyen check-in'leri kapatır (uygulamayı kapatıp gidenler)
// 2) Mekânların "içeride" sayacını gerçek sayıyla düzeltir
// 3) 24 saati geçmiş anları (fotoğraflarıyla) siler
// Hepsi 4-5 istekle yapılır (ücretsiz plan sınırı: istek başına 50)
const STALE_MS = 3 * 3600 * 1000;
async function runQuery(tok, structuredQuery) {
  const r = await fetch(`https://firestore.googleapis.com/v1/projects/${PROJECT_ID}/databases/(default)/documents:runQuery`, {
    method: "POST", headers: { Authorization: `Bearer ${tok}`, "Content-Type": "application/json" },
    body: JSON.stringify({ structuredQuery }),
  });
  if (!r.ok) throw new Error(`runQuery ${r.status}: ${(await r.text()).slice(0, 200)}`);
  return (await r.json()).filter((x) => x.document).map((x) => ({ name: x.document.name, f: fromFields(x.document.fields || {}) }));
}
async function commitWrites(tok, writes) {
  for (let i = 0; i < writes.length; i += 450) {
    const r = await fetch(`https://firestore.googleapis.com/v1/projects/${PROJECT_ID}/databases/(default)/documents:commit`, {
      method: "POST", headers: { Authorization: `Bearer ${tok}`, "Content-Type": "application/json" },
      body: JSON.stringify({ writes: writes.slice(i, i + 450) }),
    });
    if (!r.ok) throw new Error(`commit ${r.status}: ${(await r.text()).slice(0, 200)}`);
  }
}
async function hourlyCleanup(env) {
  const tok = await accessToken(JSON.parse(env.FIREBASE_SERVICE_ACCOUNT));
  const now = Date.now();
  const writes = [];

  // 1) Mekânda olan kullanıcılar (gizli moddakiler dahil): activity/{uid}.activeVenueId (sadece sunucu okur/yazar)
  const inside = await runQuery(tok, {
    from: [{ collectionId: "activity" }],
    where: { fieldFilter: { field: { fieldPath: "activeVenueId" }, op: "GREATER_THAN", value: { stringValue: "" } } },
    select: { fields: [{ fieldPath: "activeVenueId" }, { fieldPath: "activeAt" }] },
    limit: 3000,
  });
  const live = {};   // mekân → gerçek kişi sayısı
  let closed = 0;
  const root = `projects/${PROJECT_ID}/databases/(default)/documents/`;
  for (const u of inside) {
    const last = Date.parse(u.f.activeAt || 0) || 0;
    if (now - last > STALE_MS) {
      const uid = u.name.split("/").pop();
      writes.push({ update: { name: u.name, fields: {} }, updateMask: { fieldPaths: ["activeVenueId", "activeAt"] } });
      writes.push({ update: { name: root + "presence/" + uid, fields: {} }, updateMask: { fieldPaths: ["currentVenueId", "checkInAt"] } });
      closed++;
    } else {
      live[u.f.activeVenueId] = (live[u.f.activeVenueId] || 0) + 1;
    }
  }

  // 2) Sayacı sıfırdan büyük olan mekânlar + içinde birileri olanlar
  const counted = await runQuery(tok, {
    from: [{ collectionId: "businesses" }],
    where: { fieldFilter: { field: { fieldPath: "visitors" }, op: "GREATER_THAN", value: { integerValue: "0" } } },
    select: { fields: [{ fieldPath: "visitors" }] },
    limit: 3000,
  });
  const base = `projects/${PROJECT_ID}/databases/(default)/documents/businesses/`;
  const seen = new Set();
  let fixed = 0;
  for (const b of counted) {
    const id = b.name.split("/").pop();
    seen.add(id);
    const real = live[id] || 0;
    if ((b.f.visitors || 0) !== real) {
      writes.push({ update: { name: b.name, fields: { visitors: { integerValue: String(real) } } }, updateMask: { fieldPaths: ["visitors"] } });
      fixed++;
    }
  }
  for (const id in live) {
    if (!seen.has(id)) {
      // Mekân hâlâ duruyorsa (silinmemişse) sayacı yaz
      writes.push({ update: { name: base + id, fields: { visitors: { integerValue: String(live[id]) } } },
                    updateMask: { fieldPaths: ["visitors"] }, currentDocument: { exists: true } });
      fixed++;
    }
  }

  // 3) Süresi dolmuş anlar (24 saat) ve büyük fotoğrafları
  const old = await runQuery(tok, {
    from: [{ collectionId: "moments" }],
    where: { fieldFilter: { field: { fieldPath: "timestamp" }, op: "LESS_THAN", value: { timestampValue: new Date(now - 26 * 3600 * 1000).toISOString() } } },
    select: { fields: [{ fieldPath: "timestamp" }] },
    limit: 200,
  });
  for (const m of old) {
    writes.push({ delete: m.name + "/full/img" });
    writes.push({ delete: m.name });
  }

  if (writes.length) await commitWrites(tok, writes);
  let brands = {};
  try { brands = await expireBrandLinks(tok, now); } catch (e) { brands = { brandError: String((e && e.message) || e) }; }
  // En sonda: istek sınırına takılırsa diğer işler etkilenmesin
  let social = 0, privacy = 0;
  try { social = await migrateSocial(tok); } catch (e) { console.log("social migrate error: " + String((e && e.message) || e)); }
  try { privacy = await migratePrivateProfiles(tok); } catch (e) { console.log("privacy migrate error: " + String((e && e.message) || e)); }
  return { cleanup: true, closedCheckIns: closed, fixedCounters: fixed, deletedMoments: old.length, liveVenues: Object.keys(live).length, movedSocial: social, movedPrivate: privacy, ...brands };
}

// Eski hesaplar: arkadaş listesi ve istekler herkese açık profildeydi → social/{uid} kaydına taşı.
// Taşıma birleştirerek yapılır (kayıtta olanlar silinmez); profil kaydından üç alan silinir, arkadaş sayısı yazılır.
// Tek sorgu + tek toplu yazım (ücretsiz plan istek sınırı).
const SOCIAL_KEYS = ["friends", "incomingRequests", "outgoingRequests"];
async function migrateSocial(tok) {
  const legacy = await runQuery(tok, {
    from: [{ collectionId: "users" }],
    where: { unaryFilter: { field: { fieldPath: "friends" }, op: "IS_NOT_NULL" } },
    select: { fields: SOCIAL_KEYS.map((k) => ({ fieldPath: k })) },
    limit: 150,
  });
  const writes = [];
  for (const u of legacy) {
    const uid = u.name.split("/").pop();
    const tr = SOCIAL_KEYS.filter((k) => Array.isArray(u.f[k]) && u.f[k].length)
      .map((k) => ({ fieldPath: k, appendMissingElements: { values: u.f[k].map(fv) } }));
    writes.push({ update: { name: docName(`social/${uid}`), fields: {} }, updateMask: { fieldPaths: [] }, updateTransforms: tr });
    writes.push({ update: { name: u.name, fields: { friendCount: fv((Array.isArray(u.f.friends) ? u.f.friends : []).length) } },
                  updateMask: { fieldPaths: [...SOCIAL_KEYS, "friendCount"] }, currentDocument: { exists: true } });
  }
  if (writes.length) await commitWrites(tok, writes);
  return legacy.length;
}

// Eski hesaplar: herkese açık profilde kalmış e-posta, telefon, doğum tarihi ve cinsiyeti özel kayda taşı.
// Saatte en fazla 8 kişi: ücretsiz planda bir çalışmada en fazla 50 istek yapılabiliyor (kişi başı 2 istek).
// Özel kayıtta zaten olan alanın üzerine yazılmaz; herkese açık kayıttan hepsi silinir.
const PRIVATE_KEYS = ["email", "countryCode", "phone", "birthDate", "gender"];
async function migratePrivateProfiles(tok) {
  const legacy = await runQuery(tok, {
    from: [{ collectionId: "users" }],
    where: { fieldFilter: { field: { fieldPath: "birthDate" }, op: "GREATER_THAN", value: { timestampValue: "1900-01-01T00:00:00Z" } } },
    select: { fields: PRIVATE_KEYS.map((k) => ({ fieldPath: k })) },
    limit: 8,
  });
  let moved = 0;
  for (const u of legacy) {
    const uid = u.name.split("/").pop();
    const priv = (await getDoc(tok, `users/${uid}/private/profile`)) || {};
    const fields = {}, mask = [];
    for (const k of PRIVATE_KEYS) {
      if (u.f[k] === undefined || u.f[k] === null || priv[k] !== undefined) continue;
      fields[k] = k === "birthDate" ? { timestampValue: u.f[k] } : fv(u.f[k]);
      mask.push(k);
    }
    const w = [];
    if (mask.length) w.push({ update: { name: docName(`users/${uid}/private/profile`), fields }, updateMask: { fieldPaths: mask } });
    w.push({ update: { name: u.name, fields: {} }, updateMask: { fieldPaths: PRIVATE_KEYS }, currentDocument: { exists: true } });
    await commitAtomic(tok, w);
    moved++;
  }
  return moved;
}

// ---------- CHECK-IN (sunucuda doğrulanır) ----------
const CHECKIN_BASE_M = 100;      // mekâna en fazla 100 m + konum sapması…
const CHECKIN_MAX_M = 150;       // …ama toplamda kesinlikle en fazla 150 m
const CHECKIN_MAX_ACC = 100;     // konum sapması bundan büyükse check-in kabul edilmez
const REWARD_GAP_MS = 12 * 3600 * 1000;
function fv(v) {
  if (v === null || v === undefined) return { nullValue: null };
  if (typeof v === "string") return { stringValue: v };
  if (typeof v === "boolean") return { booleanValue: v };
  if (typeof v === "number") return Number.isInteger(v) ? { integerValue: String(v) } : { doubleValue: v };
  if (v instanceof Date) return { timestampValue: v.toISOString() };
  if (Array.isArray(v)) return { arrayValue: { values: v.map(fv) } };
  const fields = {}; for (const k in v) fields[k] = fv(v[k]);
  return { mapValue: { fields } };
}
const fpq = (k) => "`" + String(k).replace(/[`\\]/g, "") + "`";
function metersBetween(a1, o1, a2, o2) {
  const R = 6371000, r = Math.PI / 180;
  const x = Math.sin((a2 - a1) * r / 2) ** 2 + Math.cos(a1 * r) * Math.cos(a2 * r) * Math.sin((o2 - o1) * r / 2) ** 2;
  return 2 * R * Math.asin(Math.sqrt(x));
}
const docName = (path) => `projects/${PROJECT_ID}/databases/(default)/documents/${path}`;

// Aynı kullanıcıdan aynı anda gelen istekler: kayıt okunduktan sonra değiştiyse yazım reddedilir ve baştan denenir
const isConflict = (e) => /FAILED_PRECONDITION|ALREADY_EXISTS|ABORTED|commit 409/.test(String((e && e.message) || e));
async function getDocMeta(tok, path) {
  const r = await fetch(docUrl(path), { headers: { Authorization: `Bearer ${tok}` } });
  if (r.status === 404) return null;
  if (!r.ok) throw new Error(`firestore ${r.status}`);
  const d = await r.json();
  return { f: fromFields(d.fields || {}), updateTime: d.updateTime };
}
async function serverCheckIn(tok, uid, ref) {
  for (let i = 0; i < 3; i++) {
    try { return await checkInOnce(tok, uid, ref); }
    catch (e) { if (!isConflict(e)) throw e; }
  }
  return { error: "busy" };
}
async function serverCheckOut(tok, uid, venueId) {
  for (let i = 0; i < 3; i++) {
    try { return await checkOutOnce(tok, uid, venueId); }
    catch (e) { if (!isConflict(e)) throw e; }
  }
  return { error: "busy" };
}
async function checkInOnce(tok, uid, ref) {
  const venueId = String(ref.venueId || "");
  if (!venueId || venueId.includes("/")) return { error: "bad venue" };
  if (await getDoc(tok, `banned/${uid}`)) return { error: "banned" };
  const biz = await getDoc(tok, `businesses/${venueId}`);
  if (!biz) return { error: "no venue" };
  const lat = Number(ref.lat), lon = Number(ref.lon), acc = Math.max(0, Number(ref.acc) || 0);
  if (!isFinite(lat) || !isFinite(lon) || (lat === 0 && lon === 0)) return { error: "no location" };
  if (acc > CHECKIN_MAX_ACC) return { error: "weak location" };
  const dist = metersBetween(lat, lon, Number(biz.coordinateLat) || 0, Number(biz.coordinateLon) || 0);
  if (dist > Math.min(CHECKIN_MAX_M, CHECKIN_BASE_M + acc)) return { error: "too far" };

  const meta = await getDocMeta(tok, `activity/${uid}`);
  const state = meta ? meta.f : {};
  // Kilit: okuduğum kayıt bu arada değiştiyse bütün yazım iptal olur (sayaçlar iki kez artmaz)
  const lock = meta ? { updateTime: meta.updateTime } : { exists: false };
  const now = Date.now();
  const lastAt = Date.parse(state.lastCheckInAt || 0) || 0;
  const ghost = ref.ghost === true;
  const presencePath = `presence/${uid}`;
  // Zaten buradaysam: sayaç artmaz, sadece görünürlük güncellenir
  if (state.activeVenueId === venueId) {
    const w = /** @type {any[]} */ ([{ update: { name: docName(`activity/${uid}`), fields: { activeAt: fv(new Date()) } }, updateMask: { fieldPaths: ["activeAt"] }, currentDocument: lock }]);
    w.push(ghost
      ? { update: { name: docName(presencePath), fields: {} }, updateMask: { fieldPaths: ["currentVenueId", "checkInAt"] } }
      : { update: { name: docName(presencePath), fields: { currentVenueId: fv(venueId), checkInAt: fv(new Date()) } }, updateMask: { fieldPaths: ["currentVenueId", "checkInAt"] } });
    await commitAtomic(tok, w);
    return { ok: true, already: true };
  }
  if (ref.reveal === true) return { error: "not here" };
  // Çok sık check-in ya da imkânsız hız (ör. 1 dakikada 50 km)
  if (now - lastAt < 20 * 1000) return { error: "too fast" };
  if (lastAt && isFinite(Number(state.lastLat)) && isFinite(Number(state.lastLon))) {
    const km = metersBetween(Number(state.lastLat), Number(state.lastLon), lat, lon) / 1000;
    const hours = Math.max((now - lastAt) / 3600000, 1 / 60);
    if (km > 5 && km / hours > 300) return { error: "too fast" };
  }
  const prev = state.activeVenueId && state.activeVenueId !== venueId ? String(state.activeVenueId) : "";
  const lastHere = Date.parse(((state.lastCheckIns || {})[venueId]) || 0) || 0;
  const reward = now - lastHere > REWARD_GAP_MS;
  const day = /^\d{4}-\d{2}-\d{2}$/.test(String(ref.day || "")) ? String(ref.day) : new Date().toISOString().slice(0, 10);
  const hour = Math.min(23, Math.max(0, parseInt(ref.hour, 10) || 0));

  const writes = [];
  // Mekân: içeride +1; yeni ziyaretse toplam ve saat dağılımı
  const bt = [{ fieldPath: "visitors", increment: { integerValue: "1" } }];
  if (reward) {
    bt.push({ fieldPath: "checkInTotal", increment: { integerValue: "1" } });
    bt.push({ fieldPath: `checkInHours.${fpq(hour)}`, increment: { integerValue: "1" } });
  }
  writes.push({ update: { name: docName(`businesses/${venueId}`), fields: {} }, updateMask: { fieldPaths: [] }, updateTransforms: bt, currentDocument: { exists: true } });
  // Mekânın günlük istatistiği: yeni ziyaretse check-in +1
  if (reward) writes.push(statWrite(venueId, day, "checkIns"));
  // Sunucu kaydı (kullanıcı yazamaz): aktif mekân, son konum, mekân başına son ziyaret
  const af = { activeVenueId: fv(venueId), activeAt: fv(new Date()), lastCheckInAt: fv(new Date()), lastLat: fv(lat), lastLon: fv(lon) };
  const am = ["activeVenueId", "activeAt", "lastCheckInAt", "lastLat", "lastLon"];
  if (reward) { af.lastCheckIns = fv({ [venueId]: new Date() }); am.push(`lastCheckIns.${fpq(venueId)}`); }
  writes.push({ update: { name: docName(`activity/${uid}`), fields: af }, updateMask: { fieldPaths: am }, currentDocument: lock });
  // Kişinin kendi gece geçmişi (sadece kendisi okur; arkadaşlara kendi uygulaması açar)
  const st = /** @type {any[]} */ ([{ fieldPath: "visitedVenueIds", appendMissingElements: { values: [fv(venueId)] } }]);
  if (reward) {
    st.push({ fieldPath: "checkInDays", appendMissingElements: { values: [fv(day)] } });
    st.push({ fieldPath: `venueVisits.${fpq(venueId)}`, increment: { integerValue: "1" } });
    // Gerçek katılım kaydı (sadece kişi görür): etkinlik sürerken (başlamadan 2 saat önce – bitişe kadar) yapılan check-in
    // "gün|mekân|etkinlik|tür"  — "gidiyorum / ilgileniyorum" buraya yazılmaz
    const live = (biz.events || []).find((e) => {
      if (!e || e.isCancelled === true) return false;
      const a = Date.parse(e.startTime) || 0, b = Date.parse(e.endTime) || 0;
      return a && b && now >= a - 2 * 3600000 && now <= b;
    });
    const entry = `${day}|${venueId}|${live ? String(live.id || "") : ""}|${live ? String(live.category || "").slice(0, 40) : ""}`;
    st.push({ fieldPath: "attendLog", appendMissingElements: { values: [fv(entry)] } });
  }
  writes.push({ update: { name: docName(`users/${uid}/private/state`), fields: {} }, updateMask: { fieldPaths: [] }, updateTransforms: st });
  // Herkese görünen "şu an burada" (gizli modda yazılmaz)
  writes.push(ghost
    ? { update: { name: docName(presencePath), fields: {} }, updateMask: { fieldPaths: ["currentVenueId", "checkInAt"] } }
    : { update: { name: docName(presencePath), fields: { currentVenueId: fv(venueId), checkInAt: fv(new Date()) } }, updateMask: { fieldPaths: ["currentVenueId", "checkInAt"] } });
  if (reward) writes.push({ update: { name: docName(`users/${uid}`), fields: {} }, updateMask: { fieldPaths: [] },
                            updateTransforms: [{ fieldPath: "checkInCount", increment: { integerValue: "1" } }], currentDocument: { exists: true } });
  // Önceki mekândan çıkış da aynı işlemde (mekân silinmişse atlanır)
  if (prev && await getDoc(tok, `businesses/${prev}`)) {
    writes.push({ update: { name: docName(`businesses/${prev}`), fields: {} }, updateMask: { fieldPaths: [] },
      updateTransforms: [{ fieldPath: "visitors", increment: { integerValue: "-1" } }], currentDocument: { exists: true } });
  }
  await commitAtomic(tok, writes);
  return { ok: true, reward };
}

async function checkOutOnce(tok, uid, venueId) {
  const meta = await getDocMeta(tok, `activity/${uid}`);
  const state = meta ? meta.f : {};
  if (!meta || !state.activeVenueId || (venueId && state.activeVenueId !== venueId)) return { ok: true, already: true };
  const writes = /** @type {any[]} */ ([
    { update: { name: docName(`activity/${uid}`), fields: {} }, updateMask: { fieldPaths: ["activeVenueId", "activeAt"] }, currentDocument: { updateTime: meta.updateTime } },
    { update: { name: docName(`presence/${uid}`), fields: {} }, updateMask: { fieldPaths: ["currentVenueId", "checkInAt"] } },
  ]);
  if (await getDoc(tok, `businesses/${state.activeVenueId}`)) {
    writes.push({ update: { name: docName(`businesses/${state.activeVenueId}`), fields: {} }, updateMask: { fieldPaths: [] },
      updateTransforms: [{ fieldPath: "visitors", increment: { integerValue: "-1" } }], currentDocument: { exists: true } });
  }
  await commitAtomic(tok, writes);
  return { ok: true };
}
// ---------- TEKİL SAYAÇLAR (görüntülenme, bilet tıklaması, takipçi, duyuru, marka) ----------
// Uygulama sayacı kendisi artıramaz: sunucu kişi başına bir kez sayar. Ne sayıldığı activity/{uid}.seen'de tutulur
// (sadece sunucu yazar; 3 günden eski kayıtlar silinir).
const SEEN_MAX = 1000;
// Uygulamanın gönderdiği gün (yerel saat) bugünden en fazla 1 gün farklıysa o, değilse bugün (UTC)
function okDay(d) {
  const s = String(d || ""), now = Date.now();
  return /^\d{4}-\d{2}-\d{2}$/.test(s) && s >= dayKey(now - 86400000) && s <= dayKey(now + 86400000) ? s : dayKey(now);
}
// Mekânın günlük istatistik belgesine +1
function statWrite(venueId, day, field) {
  return { update: { name: docName(`businesses/${venueId}/stats/${day}`), fields: { day: fv(day) } }, updateMask: { fieldPaths: ["day"] },
           updateTransforms: [{ fieldPath: field, increment: { integerValue: "1" } }] };
}
// Belge var mı (sadece kimliği okunur; büyük mekân belgesi indirilmez)
async function docExists(tok, path) {
  const r = await fetch(docUrl(path) + "?mask.fieldPaths=__name__", { headers: { Authorization: `Bearer ${tok}` } });
  if (r.status === 404) return false;
  if (!r.ok) throw new Error(`firestore ${r.status}`);
  return true;
}
// Bu kişi bu anahtarı daha önce saydırdı mı? Saydırmadıysa writes ile birlikte tek seferde yaz.
async function countOnce(tok, uid, key, writes) {
  for (let i = 0; i < 3; i++) {
    try {
      const meta = await getDocMeta(tok, `activity/${uid}`);
      const seen = (meta && meta.f.seen) || {};
      if (seen[key]) return false;
      const oldest = dayKey(Date.now() - 3 * 86400000);
      const stale = Object.keys(seen).filter((k) => String(seen[k]) < oldest);
      if (Object.keys(seen).length - stale.length >= SEEN_MAX) return false;
      await commitAtomic(tok, [...writes, {
        update: { name: docName(`activity/${uid}`), fields: { seen: fv({ [key]: dayKey(Date.now()) }) } },
        updateMask: { fieldPaths: [`seen.${fpq(key)}`, ...stale.map((k) => `seen.${fpq(k)}`)] },
        currentDocument: meta ? { updateTime: meta.updateTime } : { exists: false },
      }]);
      return true;
    } catch (e) { if (!isConflict(e)) throw e; }
  }
  return false;
}
async function serverStat(tok, uid, ref) {
  const kind = String(ref.kind || "");
  const id = String(ref.id || ref.venueId || "");
  if (!id || id.includes("/") || id.length > 200) return { error: "bad id" };
  const day = okDay(ref.day);
  if (kind === "views" || kind === "ticketClicks") {
    if (!(await docExists(tok, `businesses/${id}`))) return { error: "no venue" };
    return { ok: await countOnce(tok, uid, `${kind === "views" ? "v" : "t"}|${id}|${day}`, [statWrite(id, day, kind)]) };
  }
  if (kind === "annView") {
    const col = ref.col === "creators" ? "creators" : "businesses";
    const a = String(ref.ann || "");
    if (!/^[\w-]{1,40}$/.test(a)) return { error: "bad announcement" };
    const path = `${col}/${id}/announcements/${a}`;
    if (!(await docExists(tok, path))) return { error: "no announcement" };
    return { ok: await countOnce(tok, uid, `a|${col}|${id}|${a}`, [{ update: { name: docName(path), fields: {} }, updateMask: { fieldPaths: [] },
      updateTransforms: [{ fieldPath: "views", increment: { integerValue: "1" } }], currentDocument: { exists: true } }]) };
  }
  if (kind === "brandTap" || kind === "brandView") {
    const target = kind === "brandTap" ? `brandLinks/${id}` : `brands/${id}`;
    if (!(await docExists(tok, target))) return { error: "no brand" };
    const docId = kind === "brandTap" ? id : `b_${id}`;
    const field = kind === "brandTap" ? "taps" : "views";
    const today = dayKey(Date.now());
    return { ok: await countOnce(tok, uid, `${kind === "brandTap" ? "bt" : "bv"}|${id}|${today}`, [{
      update: { name: docName(`brandStats/${docId}`), fields: {} }, updateMask: { fieldPaths: [] },
      updateTransforms: [{ fieldPath: field, increment: { integerValue: "1" } }, { fieldPath: `days.${fpq(today)}`, increment: { integerValue: "1" } }] }]) };
  }
  return { error: "unknown stat" };
}
// Takip edenlerin sayısı (tam sayım; liste kişinin kendi profilinde)
async function countFollowers(tok, list, id) {
  const r = await fetch(`https://firestore.googleapis.com/v1/projects/${PROJECT_ID}/databases/(default)/documents:runAggregationQuery`, {
    method: "POST", headers: { Authorization: `Bearer ${tok}`, "Content-Type": "application/json" },
    body: JSON.stringify({ structuredAggregationQuery: {
      structuredQuery: { from: [{ collectionId: "users" }], where: { fieldFilter: { field: { fieldPath: list }, op: "ARRAY_CONTAINS", value: { stringValue: id } } } },
      aggregations: [{ alias: "n", count: {} }] } }),
  });
  if (!r.ok) throw new Error(`count ${r.status}: ${(await r.text()).slice(0, 200)}`);
  const out = await r.json();
  return Number(((((out[0] || {}).result || {}).aggregateFields || {}).n || {}).integerValue || 0);
}
async function serverFollow(tok, uid, ref) {
  const isVenue = !!ref.venueId;
  const id = String(ref.venueId || ref.creatorId || "");
  if (!id || id.includes("/") || id.length > 200) return { error: "bad id" };
  const coll = isVenue ? "businesses" : "creators";
  if (!(await docExists(tok, `${coll}/${id}`))) return { error: "not found" };
  const list = isVenue ? "followedVenues" : "followingCreators";
  const me = (await getDoc(tok, `users/${uid}`)) || {};
  const following = (me[list] || []).includes(id);
  const n = await countFollowers(tok, list, id);
  await commitAtomic(tok, [{ update: { name: docName(`${coll}/${id}`), fields: { followerCount: fv(n) } },
    updateMask: { fieldPaths: ["followerCount"] }, currentDocument: { exists: true } }]);
  // Mekân istatistiği: günde kişi başına bir takip / bir bırakma
  if (isVenue) {
    const day = okDay(ref.day);
    const f = following ? "follows" : "unfollows";
    await countOnce(tok, uid, `${following ? "f" : "u"}|${id}|${day}`, [statWrite(id, day, f)]);
  }
  return { ok: true, followers: n };
}

// ---------- GİDİYORUM / İLGİLENİYORUM SAYACI ----------
// Kişinin özel kaydındaki (private/state) going / interested listesi esas alınır. Daha önce ne sayıldığı
// activity/{uid}.rsvp'de tutulur (sadece sunucu yazar): aynı kişi aynı etkinliği iki kez sayamaz.
const RSVP_MAX_KEYS = 200;
async function serverRsvp(tok, uid, ref) {
  for (let i = 0; i < 3; i++) {
    try { return await rsvpOnce(tok, uid, ref); }
    catch (e) { if (!isConflict(e)) throw e; }
  }
  return { error: "busy" };
}
async function rsvpOnce(tok, uid, ref) {
  const venueId = String(ref.venueId || ""), occ = String(ref.occ || "");
  const m = occ.match(/^([0-9A-Fa-f-]{36})@(\d{4}-\d{2}-\d{2})$/);
  if (!venueId || venueId.includes("/") || !m) return { error: "bad event" };
  const key = `${venueId}|${occ}`;
  const st = (await getDoc(tok, `users/${uid}/private/state`)) || {};
  const want = (st.going || []).includes(key) ? "g" : ((st.interested || []).includes(key) ? "i" : "");
  const meta = await getDocMeta(tok, `activity/${uid}`);
  const counted = (meta && meta.f.rsvp) || {};
  const had = counted[key] || "";
  if (had === want) return { ok: true, same: true };
  // Yeni sayım: etkinlik gerçekten bu mekânda olmalı ve tarihi makul olmalı (sahte anahtarla mekân kaydı şişirilemesin)
  const oldest = new Date(Date.now() - 2 * 86400000).toISOString().slice(0, 10);
  if (want) {
    if (await getDoc(tok, `banned/${uid}`)) return { error: "banned" };
    if (m[2] < oldest || m[2] > new Date(Date.now() + 400 * 86400000).toISOString().slice(0, 10)) return { error: "bad date" };
    const biz = await getDoc(tok, `businesses/${venueId}`);
    const ev = biz && (biz.events || []).find((x) => String(x.id || "").toUpperCase() === m[1].toUpperCase());
    if (!ev) return { error: "no event" };
  }
  // Eski günlerin kayıtları silinir; kişi başına en fazla 200 açık kayıt
  const stale = Object.keys(counted).filter((k) => k !== key && (k.split("@")[1] || "") < oldest);
  if (want && !had && Object.keys(counted).length - stale.length >= RSVP_MAX_KEYS) return { error: "too many" };
  const bt = [];
  if (had) bt.push({ fieldPath: `rsvp.${fpq(`${occ}_${had}`)}`, increment: { integerValue: "-1" } });
  if (want) bt.push({ fieldPath: `rsvp.${fpq(`${occ}_${want}`)}`, increment: { integerValue: "1" } });
  const af = want ? { rsvp: fv({ [key]: want }) } : {};
  const am = [`rsvp.${fpq(key)}`, ...stale.map((k) => `rsvp.${fpq(k)}`)];
  await commitAtomic(tok, [
    { update: { name: docName(`businesses/${venueId}`), fields: {} }, updateMask: { fieldPaths: [] }, updateTransforms: bt, currentDocument: { exists: true } },
    { update: { name: docName(`activity/${uid}`), fields: af }, updateMask: { fieldPaths: am },
      currentDocument: meta ? { updateTime: meta.updateTime } : { exists: false } },
  ]);
  return { ok: true };
}

// Tek parça (hepsi ya da hiçbiri) yazım
async function commitAtomic(tok, writes) {
  const r = await fetch(`https://firestore.googleapis.com/v1/projects/${PROJECT_ID}/databases/(default)/documents:commit`, {
    method: "POST", headers: { Authorization: `Bearer ${tok}`, "Content-Type": "application/json" },
    body: JSON.stringify({ writes }),
  });
  if (!r.ok) throw new Error(`commit ${r.status}: ${(await r.text()).slice(0, 300)}`);
}

// Üye numarası: 1, 2, 3… kayıt sırasına göre. İlk çalışmada mevcut herkes katılma tarihine göre numaralanır.
async function assignMemberNo(tok, uid) {
  const me = await getDoc(tok, `users/${uid}`);
  if (!me) return { error: "Profile not found." };
  if (me.memberNo) return { memberNo: me.memberNo };
  const meta = await getDocMeta(tok, "config/memberCounter");
  if (!meta) {
    const all = await runQuery(tok, { from: [{ collectionId: "users" }], select: { fields: [{ fieldPath: "joinDate" }, { fieldPath: "memberNo" }] }, limit: 50000 });
    const t = (x) => { const v = x.f.joinDate ? new Date(x.f.joinDate).getTime() : NaN; return isFinite(v) ? v : Number.MAX_SAFE_INTEGER; };
    const list = all.filter((x) => !x.f.memberNo).sort((a, b) => t(a) - t(b) || (a.name < b.name ? -1 : 1));
    let n = all.reduce((m, x) => Math.max(m, Number(x.f.memberNo) || 0), 0);
    const writes = []; let mine = 0;
    for (const x of list) {
      n += 1;
      if (x.name.endsWith(`/users/${uid}`)) mine = n;
      writes.push({ update: { name: x.name, fields: fieldsOf({ memberNo: n }) }, updateMask: { fieldPaths: ["memberNo"] } });
    }
    // Önce sayaç (yoksa oluştur: aynı anda iki kez numaralanmasın), sonra kullanıcılar
    await commitAtomic(tok, [{ update: { name: docName("config/memberCounter"), fields: fieldsOf({ n, at: new Date() }) }, currentDocument: { exists: false } }]);
    for (let i = 0; i < writes.length; i += 400) await commitAtomic(tok, writes.slice(i, i + 400));
    return { memberNo: mine || null };
  }
  const next = (Number(meta.f.n) || 0) + 1;
  await commitAtomic(tok, [
    { update: { name: docName("config/memberCounter"), fields: fieldsOf({ n: next, at: new Date() }) }, currentDocument: { updateTime: meta.updateTime } },
    { update: { name: docName(`users/${uid}`), fields: fieldsOf({ memberNo: next }) }, updateMask: { fieldPaths: ["memberNo"] }, currentDocument: { exists: true } },
  ]);
  return { memberNo: next };
}

async function migrateHistory(tok, uid, me) {
  const visited = Array.isArray(me.visitedVenueIds) ? me.visitedVenueIds.map(String) : [];
  const days = Array.isArray(me.checkInDays) ? me.checkInDays.map(String) : [];
  const visits = me.venueVisits && typeof me.venueVisits === "object" ? me.venueVisits : {};
  const fields = {}, mask = [], tr = [];
  if (visited.length) tr.push({ fieldPath: "visitedVenueIds", appendMissingElements: { values: visited.map(fv) } });
  if (days.length) tr.push({ fieldPath: "checkInDays", appendMissingElements: { values: days.map(fv) } });
  const vv = {};
  for (const k in visits) { const n = parseInt(visits[k], 10); if (n > 0) vv[k] = n; }
  if (Object.keys(vv).length) {
    const cur = ((await getDoc(tok, `users/${uid}/private/state`)) || {}).venueVisits || {};
    for (const k in vv) { fields.venueVisits = fields.venueVisits || { mapValue: { fields: {} } }; fields.venueVisits.mapValue.fields[k] = fv(Math.max(vv[k], Number(cur[k]) || 0)); mask.push(`venueVisits.${fpq(k)}`); }
  }
  if (!mask.length && !tr.length) return { ok: true };
  await commitWrites(tok, [{ update: { name: docName(`users/${uid}/private/state`), fields }, updateMask: { fieldPaths: mask }, updateTransforms: tr }]);
  return { ok: true };
}

// ---------- Firebase kimlik jetonu doğrulama ----------
let jwks = null, jwksAt = 0;
async function verifyIdToken(t) {
  const [h, p, s] = String(t).split(".");
  if (!h || !p || !s) throw new Error("missing token");
  const header = JSON.parse(b64urlToString(h));
  const payload = JSON.parse(b64urlToString(p));
  const now = Math.floor(Date.now() / 1000);
  if (payload.aud !== PROJECT_ID || payload.iss !== `https://securetoken.google.com/${PROJECT_ID}`) throw new Error("wrong project");
  if (!payload.sub || payload.exp < now || payload.iat > now + 300) throw new Error("expired token");
  if (!jwks || Date.now() - jwksAt > 3600 * 1000) {
    const r = await fetch("https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com");
    jwks = (await r.json()).keys || [];
    jwksAt = Date.now();
  }
  const jwk = jwks.find((k) => k.kid === header.kid);
  if (!jwk) throw new Error("unknown key");
  const key = await crypto.subtle.importKey("jwk", { kty: jwk.kty, n: jwk.n, e: jwk.e, alg: "RS256", ext: true },
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["verify"]);
  const ok = await crypto.subtle.verify("RSASSA-PKCS1-v1_5", key, b64urlToBytes(s), new TextEncoder().encode(`${h}.${p}`));
  if (!ok) throw new Error("bad signature");
  return payload; // sub = kullanıcı kimliği; email / email_verified rehber eşleştirmede kullanılır
}

// ---------- Servis hesabıyla Google erişim jetonu ----------
let cachedTok = null, tokExp = 0;
async function accessToken(sa) {
  if (cachedTok && Date.now() < tokExp - 60 * 1000) return cachedTok;
  const now = Math.floor(Date.now() / 1000);
  const head = bytesToB64url(new TextEncoder().encode(JSON.stringify({ alg: "RS256", typ: "JWT" })));
  const claim = bytesToB64url(new TextEncoder().encode(JSON.stringify({
    iss: sa.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging https://www.googleapis.com/auth/datastore",
    aud: "https://oauth2.googleapis.com/token", iat: now, exp: now + 3600,
  })));
  const pem = sa.private_key.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  const der = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
  const sig = new Uint8Array(await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(`${head}.${claim}`)));
  const r = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: `grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer&assertion=${head}.${claim}.${bytesToB64url(sig)}`,
  });
  const j = await r.json();
  if (!j.access_token) throw new Error("google auth failed");
  cachedTok = j.access_token;
  tokExp = Date.now() + (j.expires_in || 3600) * 1000;
  return cachedTok;
}

// ---------- OpenStreetMap ----------
// Uygulamadaki NoctOSM.type ile aynı eşleme
function osmType(t) {
  const name = String(t.name || "").toLowerCase();
  if (t.leisure === "stadium") return "Stadium";
  if (t.leisure === "sports_hall") return name.includes("arena") ? "Arena" : "Sports Hall";
  switch (t.amenity) {
    case "theatre": {
      const tt = String(t["theatre:type"] || "").toLowerCase(), g = String(t["theatre:genre"] || "").toLowerCase();
      if (tt === "amphi" || tt === "open_air") return (t.historic || name.includes("antik") || name.includes("ancient")) ? "Ancient Theatre" : "Open-air Theatre";
      if (g.includes("opera") || name.includes("opera")) return "Opera House";
      if (g.includes("concert") || g.includes("philharmonic") || name.includes("konser") || name.includes("concert")) return "Concert Hall";
      return "Theatre Hall";
    }
    case "concert_hall": return "Concert Hall";
    case "arts_centre": return "Culture Center";
    case "events_venue": return "Event Venue";
    case "exhibition_centre": return "Exhibition Center";
    case "conference_centre": return "Convention Center";
  }
  if (t.tourism === "museum") return "Museum";
  if (t.shop === "mall") return "Shopping Mall";
  if (t.place === "square") return "Square";
  if (t.leisure === "park" && t.wikidata) return "Park";
  if (t.natural === "beach") return ["private", "no", "customers"].includes(String(t.access || "").toLowerCase()) ? null : "Public Beach";
  if (t.man_made === "pier") return "Pier & Waterfront";
  return null;
}
// ---------- CANLILIK (mekân ve sanatçı kartlarındaki hale) ----------
// Mekân: son 7 gündeki check-in artışı ×3 + bu hafta (±7 gün) etkinliklerine "gidiyorum" diyenler.
// Sanatçı: son 7 gündeki yeni takipçi ×2 + yaklaşan 7 gündeki etkinlikleri ×5 + o etkinliklere "gidiyorum".
// Her mekân kendi ilindekilerle karşılaştırılır: en canlı %10 → 2 (🔥), sonraki %20 → 1 (✨). En az 6 puan gerekir.
// Geçmiş için her gün sayaç fotoğrafı "heatHist" alanında tutulur (14 gün).
function fsVal(v) {
  if (v === null || v === undefined) return { nullValue: null };
  if (typeof v === "boolean") return { booleanValue: v };
  if (typeof v === "number") return Number.isInteger(v) ? { integerValue: String(v) } : { doubleValue: v };
  if (typeof v === "string") return { stringValue: v };
  if (Array.isArray(v)) return { arrayValue: { values: v.map(fsVal) } };
  const f = {}; for (const k in v) f[k] = fsVal(v[k]);
  return { mapValue: { fields: f } };
}
function dayKey(ms) { return new Date(ms).toISOString().slice(0, 10); }
function tierOf(list) {
  // list: [{id, score, group}] → {id: tier}
  const out = {}, groups = {};
  for (const x of list) (groups[x.group] = groups[x.group] || []).push(x);
  for (const g of Object.values(groups)) {
    g.sort((a, b) => b.score - a.score);
    const n = g.length, top = Math.max(1, Math.ceil(n * 0.1)), next = Math.max(1, Math.ceil(n * 0.3));
    g.forEach((x, i) => { out[x.id] = x.score < 6 ? 0 : (i < top ? 2 : (i < next ? 1 : 0)); });
  }
  return out;
}
async function computeHeat(env) {
  const tok = await accessToken(JSON.parse(env.FIREBASE_SERVICE_ACCOUNT));
  const now = Date.now(), today = dayKey(now), weekAgo = dayKey(now - 7 * 86400000), weekAhead = dayKey(now + 7 * 86400000);
  const oldest = dayKey(now - 14 * 86400000);
  const base = `projects/${PROJECT_ID}/databases/(default)/documents/`;
  const writes = [];
  const pastValue = (hist, cur) => {
    // 7 gün önceki (yoksa en eski) sayaç
    const days = Object.keys(hist || {}).filter((d) => d <= weekAgo).sort();
    if (days.length) return hist[days[days.length - 1]];
    const all = Object.keys(hist || {}).sort();
    return all.length ? hist[all[0]] : cur;
  };
  const trimHist = (hist, cur) => {
    const h = {}; for (const d in hist || {}) if (d >= oldest) h[d] = hist[d];
    h[today] = cur; return h;
  };
  const goingIn = (rsvp, from, to) => {
    let n = 0;
    for (const k in rsvp || {}) {
      const m = k.match(/@(\d{4}-\d{2}-\d{2})_g$/);
      if (m && m[1] >= from && m[1] <= to) n += Number(rsvp[k]) || 0;
    }
    return n;
  };

  // MEKÂNLAR
  const bizs = await runQuery(tok, {
    from: [{ collectionId: "businesses" }],
    select: { fields: ["checkInTotal", "rsvp", "country", "province", "heat", "heatHist", "events"].map((f) => ({ fieldPath: f })) },
    limit: 5000,
  });
  const vList = [], artistGoing = {}, artistEvents = {};
  for (const b of bizs) {
    const id = b.name.split("/").pop(), f = b.f;
    const cur = Number(f.checkInTotal) || 0;
    const score = (cur - pastValue(f.heatHist, cur)) * 3 + goingIn(f.rsvp, weekAgo, weekAhead);
    vList.push({ id, score, group: `${f.country || ""}|${f.province || ""}`, f, cur });
    // Sanatçıların bu haftaki etkinlikleri
    for (const e of f.events || []) {
      const st = String(e.startTime || "");
      const d = st.slice(0, 10);
      if (e.isCancelled === true || !d || d < today || d > weekAhead) continue;
      const ids = new Set([e.creatorId, ...(e.artistIds || [])].filter(Boolean));
      const g = goingIn(f.rsvp, d, d);
      for (const c of ids) { artistEvents[c] = (artistEvents[c] || 0) + 1; artistGoing[c] = (artistGoing[c] || 0) + g; }
    }
  }
  const vt = tierOf(vList);
  for (const v of vList) {
    if (v.cur === 0 && !v.f.heat && !v.f.heatHist) continue;   // hiç hareket yok: yazma
    writes.push({ update: { name: base + "businesses/" + v.id, fields: { heat: fsVal(vt[v.id] || 0), heatHist: fsVal(trimHist(v.f.heatHist, v.cur)) } },
      updateMask: { fieldPaths: ["heat", "heatHist"] } });
  }

  // SANATÇILAR (tek grup: hepsi birlikte)
  const cs = await runQuery(tok, {
    from: [{ collectionId: "creators" }],
    select: { fields: ["followerCount", "heat", "heatHist"].map((f) => ({ fieldPath: f })) },
    limit: 5000,
  });
  const cList = [];
  for (const c of cs) {
    const id = c.name.split("/").pop(), f = c.f, cur = Number(f.followerCount) || 0;
    const score = (cur - pastValue(f.heatHist, cur)) * 2 + (artistEvents[id] || 0) * 5 + (artistGoing[id] || 0);
    cList.push({ id, score, group: "all", f, cur });
  }
  const ct = tierOf(cList);
  for (const c of cList) {
    writes.push({ update: { name: base + "creators/" + c.id, fields: { heat: fsVal(ct[c.id] || 0), heatHist: fsVal(trimHist(c.f.heatHist, c.cur)) } },
      updateMask: { fieldPaths: ["heat", "heatHist"] } });
  }
  await commitWrites(tok, writes);
  return { venues: vList.length, hotVenues: Object.values(vt).filter((x) => x > 0).length, artists: cList.length, hotArtists: Object.values(ct).filter((x) => x > 0).length };
}

// ---------- Yer önbelleği (herkes için ortak) ----------
// Harita 0.1°'lik karelere bölünür. Bir kareye ilk bakan kişi için OpenStreetMap'e sorulur,
// sonuç 14 gün Cloudflare KV'de (PLACES) saklanır; sonra bakan herkes anında alır.
const PLACE_QUERY = (b) => `[out:json][timeout:25];(` +
  `nwr["leisure"="stadium"]["name"](${b});nwr["leisure"="sports_hall"]["name"](${b});` +
  `nwr["amenity"~"^(theatre|concert_hall|arts_centre|events_venue|exhibition_centre|conference_centre)$"]["name"](${b});` +
  `nwr["tourism"="museum"]["name"](${b});nwr["shop"="mall"]["name"](${b});nwr["place"="square"]["name"](${b});` +
  `nwr["leisure"="park"]["name"]["wikidata"](${b});nwr["natural"="beach"]["name"](${b});nwr["man_made"="pier"]["name"](${b});` +
  `);out center tags 400;`;
const OVERPASS = ["https://overpass-api.de/api/interpreter", "https://overpass.private.coffee/api/interpreter",
  "https://maps.mail.ru/osm/tools/overpass/api/interpreter", "https://overpass.kumi.systems/api/interpreter"];

function tileKey(raw) {
  const m = String(raw || "").match(/^(-?\d{1,2}(?:\.\d)?)_(-?\d{1,3}(?:\.\d)?)$/);
  if (!m) return null;
  const la = Math.round(parseFloat(m[1]) * 10) / 10, lo = Math.round(parseFloat(m[2]) * 10) / 10;
  if (Math.abs(la) > 85 || Math.abs(lo) > 180) return null;
  return { key: `t_${la.toFixed(1)}_${lo.toFixed(1)}`, la, lo };
}
async function overpassRaw(q, errs = []) {
  // Tüm sunuculara aynı anda; ilk düzgün cevap
  const ctrls = OVERPASS.map(() => new AbortController());
  try {
    return await Promise.any(OVERPASS.map(async (ep, i) => {
      const r = await fetch(ep, { method: "POST", signal: ctrls[i].signal,
        headers: { "Content-Type": "application/x-www-form-urlencoded", "User-Agent": "Noct/2.0 (place cache)" },
        body: "data=" + encodeURIComponent(q) });
      if (!r.ok) { errs.push(`${new URL(ep).host} ${r.status}`); throw new Error(String(r.status)); }
      const t = await r.text();
      if (!t.trimStart().startsWith("{") || !t.includes('"elements"')) { errs.push(`${new URL(ep).host} bad ${t.slice(0, 60)}`); throw new Error("bad"); }
      ctrls.forEach((c, j) => { if (j !== i) c.abort(); });
      return t;
    }));
  } catch (e) { return null; }
}
async function placesTile(env, raw) {
  const t = tileKey(raw);
  if (!t) return json({ error: "bad tile" }, 400);
  const headers = { "Content-Type": "application/json", "Cache-Control": "public, max-age=86400" };
  if (env.PLACES) {
    const hit = await env.PLACES.get(t.key);
    if (hit) return new Response(hit, { headers: { ...headers, "X-Noct-Cache": "hit" } });
  }
  // Cloudflare'den OpenStreetMap'e ulaşılamıyor (504/521): bekletmeden "yok" de, telefon kendisi alır ve buraya gönderir
  if (env.PLACES) return json({ miss: true }, 404);
  const errs = [];
  const body = await overpassRaw(PLACE_QUERY(`${t.la.toFixed(1)},${t.lo.toFixed(1)},${(t.la + 0.1).toFixed(1)},${(t.lo + 0.1).toFixed(1)}`), errs);
  if (!body) return json({ error: "overpass unavailable", detail: errs }, 503);
  if (env.PLACES) await env.PLACES.put(t.key, body, { expirationTtl: 14 * 86400 });
  return new Response(body, { headers: { ...headers, "X-Noct-Cache": "miss" } });
}
// Saatte bir: büyük şehirlerin karelerini önceden hazırla (her seferinde en fazla 8 kare)
const WARM_CITIES = [
  [41.01, 28.98], [41.04, 29.03], [40.99, 29.05], [41.07, 28.80], [40.91, 29.17], // İstanbul
  [39.93, 32.85], [38.42, 27.14], [36.89, 30.70], [40.19, 29.06], [37.03, 27.43], [37.00, 28.33],
  [36.80, 34.62], [37.87, 32.48], [39.77, 30.52], [41.00, 39.72], [37.07, 37.38], [40.65, 35.83],
  [36.55, 32.00], [38.46, 27.08], [37.76, 29.09], [40.77, 29.94], [41.29, 36.33],
  [51.51, -0.13], [48.86, 2.35], [52.52, 13.40], [41.39, 2.17], [41.90, 12.50], [52.37, 4.90], [40.71, -74.0], [25.20, 55.27],
];
async function warmPlaces(env) {
  if (!env.PLACES) return;
  let done = 0;
  for (const [la0, lo0] of WARM_CITIES) {
    const bla = Math.floor(la0 * 10) / 10, blo = Math.floor(lo0 * 10) / 10;
    for (const dla of [-0.1, 0, 0.1]) for (const dlo of [-0.1, 0, 0.1]) {
      if (done >= 8) return;
      const t = tileKey(`${(bla + dla).toFixed(1)}_${(blo + dlo).toFixed(1)}`);
      if (!t || await env.PLACES.get(t.key)) continue;
      const body = await overpassRaw(PLACE_QUERY(`${t.la.toFixed(1)},${t.lo.toFixed(1)},${(t.la + 0.1).toFixed(1)},${(t.lo + 0.1).toFixed(1)}`));
      if (body) await env.PLACES.put(t.key, body, { expirationTtl: 14 * 86400 });
      done++;
    }
  }
}

async function osmElement(kind, id) {
  const q = `[out:json][timeout:20];${kind}(${id});out center tags;`;
  for (const ep of ["https://overpass-api.de/api/interpreter", "https://overpass.kumi.systems/api/interpreter"]) {
    try {
      const r = await fetch(ep, { method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded", "User-Agent": "Noct/2.0 (push server)" },
        body: "data=" + encodeURIComponent(q) });
      if (!r.ok) continue;
      const j = await r.json();
      if (j.elements && j.elements[0]) return j.elements[0];
    } catch (e) {}
  }
  return null;
}

// ---------- Firestore (REST) ----------
function docUrl(path) {
  return `https://firestore.googleapis.com/v1/projects/${PROJECT_ID}/databases/(default)/documents/` +
    path.split("/").map(encodeURIComponent).join("/");
}
async function getDoc(tok, path) {
  const r = await fetch(docUrl(path), { headers: { Authorization: `Bearer ${tok}` } });
  if (r.status === 404) return null;
  if (!r.ok) throw new Error(`firestore ${r.status}`);
  const d = await r.json();
  return fromFields(d.fields || {});
}
async function listIds(tok, collection) {
  const r = await fetch(docUrl(collection) + "?pageSize=50&mask.fieldPaths=__name__", { headers: { Authorization: `Bearer ${tok}` } });
  if (!r.ok) return [];
  const j = await r.json();
  return (j.documents || []).map((d) => d.name.split("/").pop());
}
async function deleteDoc(tok, path) {
  await fetch(docUrl(path), { method: "DELETE", headers: { Authorization: `Bearer ${tok}` } });
}
function fromFields(f) {
  const o = {};
  for (const k in f) o[k] = val(f[k]);
  return o;
}
function val(v) {
  if ("stringValue" in v) return v.stringValue;
  if ("integerValue" in v) return Number(v.integerValue);
  if ("doubleValue" in v) return v.doubleValue;
  if ("booleanValue" in v) return v.booleanValue;
  if ("timestampValue" in v) return v.timestampValue;
  if ("arrayValue" in v) return (v.arrayValue.values || []).map(val);
  if ("mapValue" in v) return fromFields(v.mapValue.fields || {});
  return null;
}

// ---------- Firebase Cloud Messaging ----------
function topicName(raw) {
  return String(raw).replace(/[^a-zA-Z0-9\-_.~]/g, "_");
}
async function sendFCM(tok, dest, title, body, link, thread) {
  const r = await fetch(`https://fcm.googleapis.com/v1/projects/${PROJECT_ID}/messages:send`, {
    method: "POST",
    headers: { Authorization: `Bearer ${tok}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      message: {
        ...dest,
        notification: { title, body },
        data: { link: link || "" },
        apns: { payload: { aps: { sound: "default", "thread-id": thread || "noct" } } },
      },
    }),
  });
  if (r.ok) return true;
  const e = await r.text();
  if (r.status === 404 || e.includes("UNREGISTERED")) return "unregistered";
  return `${r.status} ${e.slice(0, 300)}`;
}

// ---------- yardımcılar ----------
function json(o, status = 200) {
  return new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json" } });
}
function b64urlToBytes(s) {
  s = s.replace(/-/g, "+").replace(/_/g, "/");
  while (s.length % 4) s += "=";
  return Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
}
function b64urlToString(s) {
  return new TextDecoder().decode(b64urlToBytes(s));
}
function bytesToB64url(bytes) {
  let bin = "";
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

// ---------- MARKA BAĞLANTILARI (talep / onay / bitirme sunucuda) ----------
const BRAND_KINDS = { eventSponsor: "event", eventSupport: "event", venuePartner: "venue", artistPartner: "artist", artistAmbassador: "artist", seriesSponsor: "series", seriesSupport: "series" };
const BRAND_KIND_TR = { eventSponsor: "resmî sponsor", eventSupport: "etkinlik desteği", venuePartner: "resmî partner", artistPartner: "sponsor", artistAmbassador: "marka elçisi", seriesSponsor: "resmî sponsor", seriesSupport: "seri desteği" };
const BRAND_KIND_EN = { eventSponsor: "official sponsor", eventSupport: "event support", venuePartner: "official partner", artistPartner: "sponsor", artistAmbassador: "brand ambassador", seriesSponsor: "official sponsor", seriesSupport: "series support" };
const DEFAULT_BLOCKED = { alcohol: ["TR"], tobacco: ["TR"], betting: ["TR"] };
const MAX_LINK_MS = 366 * 864e5;
function countryOf(lat, lon) {
  if (!lat && !lon) return "";
  return (lat >= 35.8 && lat <= 42.2 && lon >= 25.6 && lon <= 44.9) ? "TR" : "XX";
}
function rankOf(d, uid) {
  if (!d || !uid) return 0;
  if (d.ownerId === uid) return 5;
  return { owner: 4, manager: 3, events: 2, staff: 1 }[(d.team || {})[uid]] || 0;
}
const fieldsOf = (o) => fv(o).mapValue.fields;
const shortId = () => crypto.randomUUID().replace(/-/g, "").slice(0, 20);

// Hedefi bul ve doğrula: anahtar, ad, ülke, hedef tarafındaki kişiler, kimin onay verebileceği
async function brandTarget(tok, type, r) {
  if (type === "event" || type === "venue") {
    const v = String(r.venueId || "");
    const biz = v && await getDoc(tok, `businesses/${v}`);
    if (!biz) return { error: "Venue not found." };
    const party = [biz.ownerId, ...(biz.teamIds || [])].filter(Boolean);
    if (!party.length) return { error: "This venue isn't managed on Noct yet." };
    const country = countryOf(biz.coordinateLat, biz.coordinateLon);
    if (type === "venue") {
      return { key: `venue:${v}`, name: biz.name || "", venueId: v, country, party, owners: party.filter((u) => rankOf(biz, u) >= 4), can: (u) => rankOf(biz, u) >= 3 };
    }
    const eid = String(r.eventId || "");
    const ev = (biz.events || []).find((e) => e && e.id === eid);
    if (!ev || ev.isCancelled === true) return { error: "Event not found." };
    return { key: `event:${v}:${eid}`, name: `${ev.title || ""} · ${biz.name || ""}`, venueId: v, eventId: eid, country, party, owners: party.filter((u) => rankOf(biz, u) >= 4),
             evStart: Date.parse(ev.startTime) || 0, evEnd: Date.parse(ev.endTime) || 0, can: (u) => rankOf(biz, u) >= 2 };
  }
  let cid = String(r.creatorId || ""), s = null, sid = "";
  if (type === "series") {
    sid = String(r.seriesId || "");
    s = sid && await getDoc(tok, `series/${sid}`);
    if (!s || s.status !== "published") return { error: "Series not found." };
    cid = s.ownerCreatorId;
  }
  const c = cid && await getDoc(tok, `creators/${cid}`);
  if (!c) return { error: "Profile not found." };
  if (c.kind === "manager") return { error: "Pick an artist profile." };
  const del = ((c.delegates || {}).brands || []);
  const party = [...new Set([c.ownerId, ...(c.teamIds || []), ...del].filter(Boolean))];
  const can = (u) => rankOf(c, u) >= 3 || del.includes(u);
  const owners = [c.ownerId].filter(Boolean);
  if (type === "series") return { key: `series:${sid}`, name: s.title || "", seriesId: sid, creatorId: cid, country: "", party, owners, can };
  return { key: `artist:${cid}`, name: c.name || "", creatorId: cid, country: c.countryCode || "TR", party, owners, can };
}
async function brandRules(tok) {
  const r = await getDoc(tok, "config/brandRules");
  return (r && r.blocked && typeof r.blocked === "object") ? r.blocked : DEFAULT_BLOCKED;
}
function linkNotice(l, key) {
  const k = l.kind;
  return {
    tr: () => {
      const t = { brandRequest: ["Marka işbirliği talebi", `${l.brandName} · ${l.targetName} · ${BRAND_KIND_TR[k] || ""} · Onayın bekleniyor`],
                  brandApproved: [`${l.brandName} işbirliği onaylandı ✓`, `${l.targetName} · ${BRAND_KIND_TR[k] || ""}`],
                  brandRejected: [`${l.brandName} işbirliği`, `${l.targetName} · onaylanmadı`],
                  brandEnded: [`${l.brandName} işbirliği sona erdi`, l.targetName] }[key];
      return t;
    },
    en: () => {
      const t = { brandRequest: ["Brand partnership request", `${l.brandName} · ${l.targetName} · ${BRAND_KIND_EN[k] || ""} · Waiting for you`],
                  brandApproved: [`${l.brandName} partnership approved ✓`, `${l.targetName} · ${BRAND_KIND_EN[k] || ""}`],
                  brandRejected: [`${l.brandName} partnership`, `${l.targetName} · declined`],
                  brandEnded: [`${l.brandName} partnership ended`, l.targetName] }[key];
      return t;
    },
  };
}
function brandPush(uids, l, key) {
  const n = linkNotice(l, key);
  return [...new Set(uids)].filter(Boolean).map((uid) => ({ uid, link: "", thread: "brands", make: (lang) => (lang === "tr" ? n.tr() : n.en()) }));
}
async function brandSideOf(tok, l, sender) {
  const brand = await getDoc(tok, `brands/${l.brandId}`);
  const isBrand = !!brand && (brand.managerIds || []).includes(sender);
  const t = await brandTarget(tok, l.targetType, l);
  const isTarget = !t.error && t.can(sender);
  if (isTarget && l.createdSide === "brand") return { side: "target", brand, t };
  if (isBrand && l.createdSide === "target") return { side: "brand", brand, t };
  return { side: isBrand ? "brand" : (isTarget ? "target" : null), brand, t };
}

async function brandLinkRequest(tok, sender, r) {
  const side = r.side === "target" ? "target" : "brand";
  const kind = String(r.kind || "");
  const type = BRAND_KINDS[kind];
  if (!type) return { error: "Pick a type." };
  const brandId = String(r.brandId || "");
  const brand = brandId && await getDoc(tok, `brands/${brandId}`);
  if (!brand || brand.verified !== true || brand.status === "suspended" || !brand.logo) return { error: "This brand isn't verified on Noct." };
  const now = Date.now(), start = Number(r.startAt), end = Number(r.endAt);
  if (!isFinite(start) || !isFinite(end) || end <= start || end <= now) return { error: "Check the dates." };
  if (end - start > MAX_LINK_MS) return { error: "A partnership can last at most 12 months." };
  if (start < now - 3 * 864e5) return { error: "The start date can't be in the past." };
  const t = await brandTarget(tok, type, r);
  if (t.error) return { error: t.error };
  if (type === "event" && (start > t.evEnd || end < t.evStart)) return { error: "The dates must cover the event." };
  // Kendi markası: sponsor gibi gösterilmez (profilde "Markaları" olarak görünür)
  const founders = brand.founderCreatorIds || [];
  if ((t.creatorId && founders.includes(t.creatorId)) || (t.owners || []).some((u) => (brand.managerIds || []).includes(u))) {
    return { error: "This is your own brand. It shows on your profile under Brands, not as a sponsor." };
  }
  const blocked = (await brandRules(tok))[brand.sector] || [];
  if (blocked.length && type !== "series" && (!t.country || blocked.includes(t.country))) {
    return { error: "Brands in this sector can't be linked to partners in this country." };
  }
  if (side === "brand" ? !(brand.managerIds || []).includes(sender) : !t.can(sender)) return { error: "You can't send this request." };
  const same = await runQuery(tok, {
    from: [{ collectionId: "brandLinks" }],
    where: { fieldFilter: { field: { fieldPath: "targetKey" }, op: "EQUAL", value: { stringValue: t.key } } },
    limit: 300,
  });
  if (same.some((x) => x.f.brandId === brandId && x.f.kind === kind && (x.f.status === "pending" || (x.f.status === "active" && Date.parse(x.f.endAt) > now)))) {
    return { error: "There's already a request or partnership like this." };
  }
  const day = dayKey(now);
  const q = await getDoc(tok, `brandQuota/${sender}`);
  const used = q && q.day === day ? (q.n || 0) : 0;
  if (used >= (side === "brand" ? 30 : 10)) return { error: "Too many requests today. Try again tomorrow." };
  const id = shortId();
  const at = new Date();
  const l = {
    brandId, brandName: brand.name || "", kind, targetType: type, targetKey: t.key, targetName: String(t.name).slice(0, 120),
    venueId: t.venueId || "", eventId: t.eventId || "", creatorId: t.creatorId || "", seriesId: t.seriesId || "",
    startAt: new Date(start), endAt: new Date(end), status: "pending", createdSide: side, createdBy: sender, createdAt: at,
    countryCode: t.country || "", sector: brand.sector || "", note: String(r.note || "").slice(0, 200),
    partyIds: [...new Set([...(brand.managerIds || []), ...t.party])].filter(Boolean),
  };
  l[side === "brand" ? "brandApproval" : "targetApproval"] = { by: sender, at };
  await commitAtomic(tok, [
    { update: { name: docName(`brandLinks/${id}`), fields: fieldsOf(l) }, currentDocument: { exists: false } },
    { update: { name: docName(`brandLinks/${id}/log/${shortId()}`), fields: fieldsOf({ action: "created", by: sender, side, at, note: l.note }) } },
    { update: { name: docName(`brandQuota/${sender}`), fields: fieldsOf({ day, n: used + 1 }) } },
  ]);
  const other = side === "brand" ? t.party : (brand.managerIds || []);
  return { ok: true, id, push: brandPush(other.filter((u) => u !== sender), l, "brandRequest") };
}

async function brandLinkRespond(tok, sender, r) {
  const id = String(r.linkId || "");
  const meta = id && await getDocMeta(tok, `brandLinks/${id}`);
  if (!meta || meta.f.status !== "pending") return { error: "This request is no longer waiting." };
  const l = meta.f;
  const { side, brand } = await brandSideOf(tok, l, sender);
  if (!side || side === l.createdSide) return { error: "Only the other side can answer this request." };
  const accept = r.accept === true;
  if (accept && (!brand || brand.verified !== true || brand.status === "suspended")) return { error: "This brand isn't verified on Noct." };
  if (accept && Date.parse(l.endAt) <= Date.now()) return { error: "The end date has passed. Send a new request." };
  const at = new Date();
  const upd = { status: accept ? "active" : "rejected", decidedAt: at };
  upd[side === "brand" ? "brandApproval" : "targetApproval"] = { by: sender, at };
  if (!accept) { upd.endedBy = sender; upd.endedAt = at; upd.endReason = String(r.note || "").slice(0, 200); }
  if (accept && side === "target" && typeof r.shareStats === "boolean") upd.shareStats = r.shareStats;
  await commitAtomic(tok, [
    { update: { name: docName(`brandLinks/${id}`), fields: fieldsOf(upd) }, updateMask: { fieldPaths: Object.keys(upd) }, currentDocument: { updateTime: meta.updateTime } },
    { update: { name: docName(`brandLinks/${id}/log/${shortId()}`), fields: fieldsOf({ action: accept ? "approved" : "rejected", by: sender, side, at, note: accept ? "" : upd.endReason }) } },
  ]);
  const creatorSide = l.createdSide === "brand" ? ((brand && brand.managerIds) || []) : (l.partyIds || []).filter((u) => !((brand && brand.managerIds) || []).includes(u));
  // Markayı takip edenlere haber (alkol/tütün/bahis gibi kısıtlı sektörlerde gönderilmez)
  const rules = accept ? await brandRules(tok) : {};
  const topic = (accept && brand && !(rules[brand.sector] || []).length) ? {
    name: `b_${l.brandId}`, link: "", thread: `brand_${l.brandId}`,
    make: (lang) => TEXT.brandNews[lang](l.brandName || "", l.targetName || "", (lang === "tr" ? BRAND_KIND_TR : BRAND_KIND_EN)[l.kind] || ""),
  } : null;
  return { ok: true, push: brandPush(creatorSide.filter((u) => u !== sender), l, accept ? "brandApproved" : "brandRejected"), topic };
}

async function brandLinkEnd(tok, sender, r) {
  const id = String(r.linkId || "");
  const meta = id && await getDocMeta(tok, `brandLinks/${id}`);
  if (!meta || !(meta.f.status === "pending" || meta.f.status === "active")) return { error: "This partnership has already ended." };
  const l = meta.f;
  const { side, brand } = await brandSideOf(tok, l, sender);
  if (!side) return { error: "You can't end this partnership." };
  const at = new Date();
  const upd = { status: "ended", endedBy: sender, endedAt: at, endReason: String(r.note || "").slice(0, 200) };
  await commitAtomic(tok, [
    { update: { name: docName(`brandLinks/${id}`), fields: fieldsOf(upd) }, updateMask: { fieldPaths: Object.keys(upd) }, currentDocument: { updateTime: meta.updateTime } },
    { update: { name: docName(`brandLinks/${id}/log/${shortId()}`), fields: fieldsOf({ action: "ended", by: sender, side, at, note: upd.endReason }) } },
  ]);
  const brandIds = (brand && brand.managerIds) || [];
  const otherSide = side === "brand" ? (l.partyIds || []).filter((u) => !brandIds.includes(u)) : brandIds;
  return { ok: true, push: brandPush(otherSide.filter((u) => u !== sender), l, "brandEnded") };
}

// MARKA EKİBİ: sahipler yöneticileri davet eder / çıkarır / rol verir; davet edilen kabul eder; sahip markayı kapatabilir.
// Eski markalarda ownerIds yoksa ilk yönetici sahip sayılır.
const BRAND_ROLES = ["owner", "marketing", "partnerships", "agency", "employee", "other"];
function brandOwners(b) { const o = (b.ownerIds || []).filter((u) => (b.managerIds || []).includes(u)); return o.length ? o : (b.managerIds || []).slice(0, 1); }
async function brandTeam(tok, sender, r) {
  const id = String(r.brandId || ""), action = String(r.action || "");
  const meta = id && await getDocMeta(tok, `brands/${id}`);
  if (!meta) return { error: "Brand not found." };
  const b = meta.f, mgr = [...(b.managerIds || [])], inv = [...(b.inviteIds || [])];
  const owners = brandOwners(b), isOwner = owners.includes(sender);
  let own = [...owners];
  const upd = {}, push = [];
  const notice = (uid, tr, en) => push.push({ uid, link: "", thread: `brand_${id}`, make: (lang) => (lang === "tr" ? tr : en) });
  if (b.status === "closed" && action !== "decline") return { error: "This brand profile is closed." };
  switch (action) {
    case "invite": {
      if (!isOwner) return { error: "Only a brand owner can do this." };
      const name = String(r.username || "").replace("@", "").trim().toLowerCase();
      const hit = name && await runQuery(tok, { from: [{ collectionId: "users" }], where: { fieldFilter: { field: { fieldPath: "usernameLower" }, op: "EQUAL", value: { stringValue: name } } }, limit: 1 });
      if (!hit || !hit.length) return { error: "No one with that username" };
      const uid = hit[0].name.split("/").pop();
      if (mgr.includes(uid)) return { error: "Already on the team." };
      if (inv.includes(uid)) return { error: "Already invited." };
      if (mgr.length + inv.length >= 20) return { error: "A brand team can have at most 20 people." };
      inv.push(uid); upd.inviteIds = inv;
      const roles = { ...(b.inviteRoles || {}) }; roles[uid] = BRAND_ROLES.includes(r.role) ? r.role : "employee"; upd.inviteRoles = roles;
      notice(uid, ["Marka ekibine davet", `${b.name || ""} seni ekibine davet etti. Ayarlar'dan kabul et.`], ["Brand team invite", `${b.name || ""} invited you to its team. Accept in Settings.`]);
      break;
    }
    case "cancelInvite": {
      if (!isOwner) return { error: "Only a brand owner can do this." };
      upd.inviteIds = inv.filter((u) => u !== r.uid);
      break;
    }
    case "accept": {
      if (!inv.includes(sender)) return { error: "This invite is no longer valid." };
      upd.inviteIds = inv.filter((u) => u !== sender);
      mgr.push(sender); upd.managerIds = [...new Set(mgr)];
      const role = (b.inviteRoles || {})[sender] || "employee";
      if (role === "owner") own.push(sender);
      upd.ownerIds = [...new Set(own)];
      upd.memberRoles = { ...(b.memberRoles || {}), [sender]: role };
      const roles = { ...(b.inviteRoles || {}) }; delete roles[sender]; upd.inviteRoles = roles;
      for (const o of owners) notice(o, [`${b.name || ""} ekibi`, "Davetin kabul edildi ✓"], [`${b.name || ""} team`, "Your invite was accepted ✓"]);
      break;
    }
    case "decline": {
      upd.inviteIds = inv.filter((u) => u !== sender);
      break;
    }
    case "remove": {
      const uid = String(r.uid || "");
      if (uid !== sender && !isOwner) return { error: "Only a brand owner can do this." };
      if (!mgr.includes(uid)) return { error: "Not on the team." };
      own = own.filter((u) => u !== uid);
      if (!own.length) return { error: "A brand needs at least one owner. Make someone else owner first." };
      upd.managerIds = mgr.filter((u) => u !== uid); upd.ownerIds = own;
      const mr = { ...(b.memberRoles || {}) }; delete mr[uid]; upd.memberRoles = mr;
      if (uid !== sender) notice(uid, [`${b.name || ""}`, "Artık bu markanın ekibinde değilsin."], [`${b.name || ""}`, "You're no longer on this brand's team."]);
      break;
    }
    case "setRole": {
      if (!isOwner) return { error: "Only a brand owner can do this." };
      const uid = String(r.uid || "");
      if (!mgr.includes(uid)) return { error: "Not on the team." };
      const role = BRAND_ROLES.includes(r.role) ? r.role : (r.role === "manager" ? "employee" : "");
      if (!role) return { error: "Try again." };
      own = role === "owner" ? [...new Set([...own, uid])] : own.filter((u) => u !== uid);
      if (!own.length) return { error: "A brand needs at least one owner. Make someone else owner first." };
      upd.ownerIds = own;
      upd.memberRoles = { ...(b.memberRoles || {}), [uid]: role };
      break;
    }
    case "founder": {
      // Sahip, kendi sanatçı profilini markanın kurucusu olarak gösterir / kaldırır
      if (!isOwner) return { error: "Only a brand owner can do this." };
      const cid = String(r.creatorId || "");
      const c = cid && await getDoc(tok, `creators/${cid}`);
      if (!c || c.ownerId !== sender || c.kind === "manager") return { error: "Pick your own artist profile." };
      const cur = [...(b.founderCreatorIds || [])].filter((x) => x !== cid);
      upd.founderCreatorIds = r.on === false ? cur : [...cur, cid].slice(0, 3);
      break;
    }
    case "close": {
      if (!isOwner) return { error: "Only a brand owner can do this." };
      upd.status = "closed"; upd.closedAt = new Date(); upd.closedBy = sender;
      break;
    }
    default: return { error: "Try again." };
  }
  await commitAtomic(tok, [{ update: { name: docName(`brands/${id}`), fields: fieldsOf(upd) }, updateMask: { fieldPaths: Object.keys(upd) }, currentDocument: { updateTime: meta.updateTime } }]);
  if (action === "close") {
    // Bütün bekleyen ve aktif işbirlikleri biter, karşı taraflara haber gider
    const ls = await runQuery(tok, { from: [{ collectionId: "brandLinks" }], where: { fieldFilter: { field: { fieldPath: "brandId" }, op: "EQUAL", value: { stringValue: id } } }, limit: 500 });
    const at = new Date(), writes = [];
    for (const l of ls) {
      if (l.f.status !== "active" && l.f.status !== "pending") continue;
      writes.push({ update: { name: l.name, fields: fieldsOf({ status: "ended", endedBy: sender, endedAt: at, endReason: "brand closed" }) }, updateMask: { fieldPaths: ["status", "endedBy", "endedAt", "endReason"] } });
      writes.push({ update: { name: `${l.name}/log/${shortId()}`, fields: fieldsOf({ action: "ended", by: sender, side: "brand", at, note: "brand closed" }) } });
      for (const p of brandPush((l.f.partyIds || []).filter((u) => !mgr.includes(u)), l.f, "brandEnded")) push.push(p);
    }
    for (let i = 0; i < writes.length; i += 400) await commitAtomic(tok, writes.slice(i, i + 400));
  }
  return { ok: true, push };
}

// Saatlik: süresi dolan bağlantılar "expired", hedefi silinen/iptal edilen etkinlik bağlantıları "ended"
async function expireBrandLinks(tok, now) {
  const writes = [];
  let expired = 0, gone = 0;
  const act = await runQuery(tok, {
    from: [{ collectionId: "brandLinks" }],
    where: { fieldFilter: { field: { fieldPath: "status" }, op: "EQUAL", value: { stringValue: "active" } } },
    select: { fields: [{ fieldPath: "endAt" }, { fieldPath: "targetType" }, { fieldPath: "venueId" }, { fieldPath: "eventId" }] },
    limit: 3000,
  });
  const venues = {};
  for (const l of act) {
    const at = new Date(now);
    if ((Date.parse(l.f.endAt) || 0) <= now) {
      writes.push({ update: { name: l.name, fields: fieldsOf({ status: "expired", endedAt: at, endReason: "expired" }) }, updateMask: { fieldPaths: ["status", "endedAt", "endReason"] } });
      writes.push({ update: { name: `${l.name}/log/${shortId()}`, fields: fieldsOf({ action: "expired", by: "", side: "system", at, note: "" }) } });
      expired++;
      continue;
    }
    if (l.f.targetType === "event" && l.f.venueId && Object.keys(venues).length < 120) {
      if (!(l.f.venueId in venues)) venues[l.f.venueId] = await getDoc(tok, `businesses/${l.f.venueId}`);
      const biz = venues[l.f.venueId];
      const ev = biz && (biz.events || []).find((e) => e && e.id === l.f.eventId);
      if (!ev || ev.isCancelled === true) {
        writes.push({ update: { name: l.name, fields: fieldsOf({ status: "ended", endedAt: at, endReason: "targetDeleted" }) }, updateMask: { fieldPaths: ["status", "endedAt", "endReason"] } });
        writes.push({ update: { name: `${l.name}/log/${shortId()}`, fields: fieldsOf({ action: "ended", by: "", side: "system", at, note: "Event removed or cancelled" }) } });
        gone++;
      }
    }
  }
  if (writes.length) await commitWrites(tok, writes);
  return { expiredLinks: expired, endedLinks: gone };
}

// ---------- MENAJER ↔ SANATÇI ----------
async function listSub(tok, parent, coll) {
  const r = await fetch(`https://firestore.googleapis.com/v1/projects/${PROJECT_ID}/databases/(default)/documents/${parent}:runQuery`, {
    method: "POST", headers: { Authorization: `Bearer ${tok}`, "Content-Type": "application/json" },
    body: JSON.stringify({ structuredQuery: { from: [{ collectionId: coll }], limit: 100 } }),
  });
  if (!r.ok) return [];
  return (await r.json()).filter((x) => x.document).map((x) => ({ id: x.document.name.split("/").pop(), f: fromFields(x.document.fields || {}) }));
}
// Sanatçının izin verdiği kişiler: aktif temsillerdeki menajer profillerinin sahibi + ekibi, izin türüne göre
async function syncDelegates(tok, a) {
  const reps = (await listSub(tok, `creators/${a}`, "reps")).filter((r) => r.f.status === "active");
  const del = { gigs: [], series: [], brands: [], profile: [], insights: [] };
  const mids = [];
  for (const r of reps) {
    mids.push(r.id);
    const mc = await getDoc(tok, `creators/${r.id}`);
    const people = [(mc && mc.ownerId) || r.f.managerOwnerId, ...((mc && mc.teamIds) || [])].filter(Boolean);
    const p = r.f.perms || {};
    for (const k of Object.keys(del)) if (p[k] === true) del[k].push(...people);
  }
  for (const k in del) del[k] = [...new Set(del[k])].sort();
  await commitWrites(tok, [{ update: { name: docName(`creators/${a}`), fields: fieldsOf({ delegates: del, managerIds: mids.sort() }) },
    updateMask: { fieldPaths: ["delegates", "managerIds"] }, currentDocument: { exists: true } }]);
  return del;
}

// Partner (mekân / sanatçı) toplam sayılarını markayla paylaşır ya da paylaşmayı keser
async function brandLinkShare(tok, sender, r) {
  const id = String(r.linkId || "");
  const meta = id && await getDocMeta(tok, `brandLinks/${id}`);
  if (!meta || !(meta.f.status === "pending" || meta.f.status === "active")) return { error: "This partnership has already ended." };
  const t = await brandTarget(tok, meta.f.targetType, meta.f);
  if (t.error || !t.can(sender)) return { error: "Only the partner can change this." };
  const on = r.on === true, at = new Date();
  await commitAtomic(tok, [
    { update: { name: docName(`brandLinks/${id}`), fields: fieldsOf({ shareStats: on }) }, updateMask: { fieldPaths: ["shareStats"] }, currentDocument: { updateTime: meta.updateTime } },
    { update: { name: docName(`brandLinks/${id}/log/${shortId()}`), fields: fieldsOf({ action: on ? "statsShared" : "statsHidden", by: sender, side: "target", at, note: "" }) } },
  ]);
  return { ok: true, push: [] };
}


// ---------- REHBERDEN ARKADAŞ BULMA (sunucu tarafı) ----------
// İstemci rehberdeki telefon/e-postaları SHA-256("noct-contact-v1:" + değer) ile özetler ve sadece özetleri yollar.
// Dizin anahtarı = HMAC-SHA256(CONTACT_PEPPER, özet). Gizli anahtar sadece sunucuda olduğu için
// istemciler dizini okuyamaz; tek yol bu uç nokta ve günlük kota (tahmin ederek numara tarama engellenir).
// Gerekli gizli değişken: CONTACT_PEPPER (uzun rastgele metin). Yoksa özellik kapalı kalır.
const CONTACT_SALT = "noct-contact-v1:";
const CONTACT_MAX_PER_SCAN = 1500;
const CONTACT_SCANS_PER_DAY = 3;

async function sha256hex(s) {
  const b = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
  return [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");
}
let pepperKey = null, pepperRaw = null;
async function contactKey(env, clientHash) {
  if (!pepperKey || pepperRaw !== env.CONTACT_PEPPER) {
    pepperRaw = env.CONTACT_PEPPER;
    pepperKey = await crypto.subtle.importKey("raw", new TextEncoder().encode(pepperRaw), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  }
  const sig = await crypto.subtle.sign("HMAC", pepperKey, new TextEncoder().encode(clientHash));
  return [...new Uint8Array(sig)].map((x) => x.toString(16).padStart(2, "0")).join("");
}
// Uygulamadaki NoctContactHash.normalizePhone ile birebir aynı olmalı
function normalizePhone(raw) {
  const t = String(raw || "").trim();
  let d = t.replace(/\D/g, "");
  if (t.startsWith("+")) { /* ülke koduyla */ }
  else if (d.startsWith("00")) d = d.slice(2);
  else if (d.startsWith("0") && d.length === 11) d = "90" + d.slice(1);
  else if (d.length === 10 && d.startsWith("5")) d = "90" + d;
  return d.length >= 11 && d.length <= 15 ? d : null;
}
const isHex64 = (h) => typeof h === "string" && /^[0-9a-f]{64}$/.test(h);

async function contactSync(env, tok, uid, claims) {
  if (!env.CONTACT_PEPPER) return { ok: false, error: "not configured" };
  const priv = (await getDoc(tok, `users/${uid}/private/profile`)) || {};
  const findable = priv.findable !== false;
  const want = [];
  if (findable) {
    if (claims.email && claims.email_verified === true) want.push(await sha256hex(CONTACT_SALT + String(claims.email).trim().toLowerCase()));
    const p = normalizePhone(priv.phone);
    if (p) want.push(await sha256hex(CONTACT_SALT + p));
  }
  const keys = await Promise.all(want.map((h) => contactKey(env, h)));
  const owner = (await getDoc(tok, `contactOwners/${uid}`)) || {};
  const prev = Array.isArray(owner.keys) ? owner.keys : [];
  const writes = [];
  for (const k of prev) if (!keys.includes(k)) writes.push({ delete: docName(`contactKeys/${k}`) });
  for (const k of keys) writes.push({ update: { name: docName(`contactKeys/${k}`), fields: { uid: fv(uid) } } });
  writes.push({ update: { name: docName(`contactOwners/${uid}`), fields: { keys: fv(keys), at: fv(new Date()) } } });
  await commitAtomic(tok, writes);
  return { ok: true, count: keys.length };
}

async function contactForget(tok, uid) {
  const owner = (await getDoc(tok, `contactOwners/${uid}`)) || {};
  const writes = (Array.isArray(owner.keys) ? owner.keys : []).map((k) => ({ delete: docName(`contactKeys/${k}`) }));
  writes.push({ delete: docName(`contactOwners/${uid}`) });
  await commitAtomic(tok, writes);
  return { ok: true };
}

async function contactMatch(env, tok, uid, ref) {
  if (!env.CONTACT_PEPPER) return { ok: false, error: "not configured", matches: {} };
  const hashes = [...new Set((Array.isArray(ref.hashes) ? ref.hashes : []).filter(isHex64))].slice(0, CONTACT_MAX_PER_SCAN);
  if (!hashes.length) return { ok: true, matches: {} };
  // Günlük kota (Firestore'da, eşzamanlı isteklere karşı updateTime ön koşulu ile)
  const today = dayKey(Date.now());
  for (let i = 0; ; i++) {
    const meta = await getDocMeta(tok, `contactOwners/${uid}`);
    const q = (meta && meta.f.scan) || {};
    const used = q.day === today ? Number(q.n || 0) : 0;
    if (used >= CONTACT_SCANS_PER_DAY) return { ok: false, error: "daily limit", matches: {} };
    try {
      await commitAtomic(tok, [{
        update: { name: docName(`contactOwners/${uid}`), fields: { scan: fv({ day: today, n: used + 1 }) } },
        updateMask: { fieldPaths: ["scan"] },
        currentDocument: meta ? { updateTime: meta.updateTime } : { exists: false },
      }]);
      break;
    } catch (e) { if (!isConflict(e) || i >= 2) throw e; }
  }
  const keyOf = {};
  for (const h of hashes) keyOf[await contactKey(env, h)] = h;
  const keys = Object.keys(keyOf);
  const matches = {}; // istemci özeti → kullanıcı kimliği
  for (let i = 0; i < keys.length; i += 300) {
    const chunk = keys.slice(i, i + 300);
    const r = await fetch(`https://firestore.googleapis.com/v1/projects/${PROJECT_ID}/databases/(default)/documents:batchGet`, {
      method: "POST", headers: { Authorization: `Bearer ${tok}`, "Content-Type": "application/json" },
      body: JSON.stringify({ documents: chunk.map((k) => docName(`contactKeys/${k}`)) }),
    });
    if (!r.ok) throw new Error(`batchGet ${r.status}`);
    for (const x of await r.json()) {
      if (!x.found) continue;
      const u = val((x.found.fields || {}).uid || { nullValue: null });
      if (u && u !== uid) matches[keyOf[x.found.name.split("/").pop()]] = u;
    }
  }
  return { ok: true, matches };
}

// ---------- HIZ SINIRI ----------
// 1) Cloudflare Rate Limiting bağlaması (RATE_LIMITER) tanımlıysa onu kullanır (tüm sunucularda ortak, ücretsiz).
// 2) Yoksa bu sunucu örneğinin belleğinde kayan pencere (aynı örneğe gelen ani patlamaları keser).
// Pahalı / kötüye açık işlemlerin sınırı daha düşük.
const RATE_RULES = {
  default:        { perMin: 60,  perHour: 600 },
  contactMatch:   { perMin: 2,   perHour: 6 },
  contactSync:    { perMin: 5,   perHour: 30 },
  message:        { perMin: 30,  perHour: 400 },
  friendRequest:  { perMin: 10,  perHour: 60 },
  checkIn:        { perMin: 6,   perHour: 60 },
  announcement:   { perMin: 3,   perHour: 20 },
};
const memHits = new Map(); // `${uid}|${bucket}` → zaman damgaları
async function rateLimited(env, uid, type) {
  const rule = RATE_RULES[type] || RATE_RULES.default;
  const bucket = RATE_RULES[type] ? type : "default";
  if (env.RATE_LIMITER && typeof env.RATE_LIMITER.limit === "function") {
    try {
      const { success } = await env.RATE_LIMITER.limit({ key: `${uid}|${bucket}` });
      if (!success) return 60;
    } catch (_) { /* bağlama hatası: bellek sınırına düş */ }
  }
  const now = Date.now(), key = `${uid}|${bucket}`;
  const arr = (memHits.get(key) || []).filter((t) => now - t < 3600000);
  const lastMin = arr.filter((t) => now - t < 60000).length;
  if (lastMin >= rule.perMin) { memHits.set(key, arr); return 60; }
  if (arr.length >= rule.perHour) { memHits.set(key, arr); return 3600; }
  arr.push(now); memHits.set(key, arr);
  if (memHits.size > 5000) for (const [k, v] of memHits) { if (!v.length || now - v[v.length - 1] > 3600000) memHits.delete(k); }
  return 0;
}


// ---------- PROFİL: SON 90 GÜN (Noct Ritmi) ----------
// Uygulamadaki NoctScene.map ile aynı sözlük (etkinlik türü → alan). Bilinmeyen tür: gece hayatı.
const SCENE_MAP = (() => {
  const m = {};
  const put = (k, ws) => ws.forEach((w) => { m[w.toLowerCase()] = k; });
  put("night", ["Clubbing", "Dancing", "Rooftops", "Chill Bars", "Cocktails", "Karaoke", "Concerts", "Festivals", "Live Music",
    "Party", "DJ Set", "Concert", "Festival", "Club", "Bar", "Cocktail Bar", "Pub", "Lounge", "Nightlife",
    "Live Music Venue", "Concert Hall", "Festival Area"]);
  put("day", ["Beach Clubs", "Day Parties", "Brunch", "Picnics", "Hiking", "Day & Beach", "Outdoor", "Beach Club", "Beach",
    "Public Beach", "Open-air Venue", "Pier & Waterfront", "Park"]);
  put("wellness", ["Yoga", "Pilates", "Meditation", "Breathwork", "Sound Bath", "Sauna & Spa", "Dance Classes", "Yoga & Wellness",
    "Yoga Studio", "Pilates Studio", "Wellness & Spa"]);
  put("sport", ["Running", "Run Clubs", "Beach Runs", "Cycling", "Surfing", "Kitesurfing", "Climbing", "Padel", "Tennis", "Football",
    "Basketball", "Swimming", "Skating", "Run", "Sport", "Gym & Fitness", "Sports Club", "Climbing Gym", "Padel & Tennis",
    "Running Track", "Surf & Kite School", "Stadium", "Arena", "Sports Hall"]);
  put("culture", ["Theatre", "Stand-up", "Art & Exhibitions", "Cinema", "Workshops", "Art & Exhibition", "Film", "Workshop", "Museum",
    "Art Gallery", "Cultural Center", "Culture Center", "Stand-up Club", "Opera House", "Theatre Hall", "Open-air Theatre",
    "Ancient Theatre", "Exhibition Center"]);
  put("food", ["Wine", "Craft Beer", "Coffee", "Markets", "Food & Drink", "Market", "Restaurant", "Cafe", "Winery", "Brewery", "Bakery"]);
  return m;
})();
async function rhythmShare(tok, uid, on) {
  const card = docName(`users/${uid}/profile/card`);
  if (!on) {
    await commitAtomic(tok, [{ update: { name: card, fields: { rhythmShared: fv(false) } },
      updateMask: { fieldPaths: ["rhythmShared", "rhythm90", "rhythm90At"] } }]);
    return { ok: true, shared: false };
  }
  const st = (await getDoc(tok, `users/${uid}/private/state`)) || {};
  const cutoff = dayKey(Date.now() - 90 * 86400000);
  const counts = {}, seen = new Set();
  for (const e of Array.isArray(st.attendLog) ? st.attendLog : []) {
    const p = String(e).split("|");
    if (p.length < 3 || !p[2] || p[0] < cutoff || seen.has(e)) continue;
    seen.add(e);
    const k = SCENE_MAP[String(p[3] || "").toLowerCase()] || "night";
    counts[k] = (counts[k] || 0) + 1;
  }
  await commitAtomic(tok, [{ update: { name: card, fields: { rhythmShared: fv(true), rhythm90: fv(counts), rhythm90At: fv(new Date()) } },
    updateMask: { fieldPaths: ["rhythmShared", "rhythm90", "rhythm90At"] } }]);
  return { ok: true, shared: true, counts };
}


// ---------- MEKÂN DİZİNİ (bölgeye göre yükleme) ----------
// Uygulama mekânları "cell" (2°'lik hücre) ve "province" alanına göre sorgular, aramada "nameLower" kullanır.
// Bu iş saatte bir: eksik / eskimiş alanları doldurur, şehir başına mekân sayısını meta/venueIndex'e yazar.
// cellsReady: true olunca uygulamalar bölgesel yüklemeye geçer (öncesinde hepsini yükler).
// Uygulamadaki NoctVenueCell.id / nameKey ile birebir aynı olmalı.
const venueCell = (lat, lon) => `c${Math.floor(lat / 2)}_${Math.floor(lon / 2)}`;
const venueNameKey = (n) => String(n || "").trim().toLocaleLowerCase("tr-TR");
async function indexVenues(env) {
  const tok = await accessToken(JSON.parse(env.FIREBASE_SERVICE_ACCOUNT));
  const all = await runQuery(tok, {
    from: [{ collectionId: "businesses" }],
    select: { fields: ["coordinateLat", "coordinateLon", "lat", "lon", "province", "cell", "name", "nameLower"].map((f) => ({ fieldPath: f })) },
  });
  const provinces = {};
  const writes = [];
  let noCoord = 0;
  for (const b of all) {
    const f = b.f;
    const lat = Number(f.coordinateLat ?? f.lat ?? 0), lon = Number(f.coordinateLon ?? f.lon ?? 0);
    if (f.province) provinces[f.province] = (provinces[f.province] || 0) + 1;
    const fields = {}, mask = [];
    if (lat || lon) {
      const c = venueCell(lat, lon);
      if (f.cell !== c) { fields.cell = fv(c); mask.push("cell"); }
    } else noCoord++;
    const nk = venueNameKey(f.name);
    if (nk && f.nameLower !== nk) { fields.nameLower = fv(nk); mask.push("nameLower"); }
    if (mask.length) writes.push({ update: { name: b.name, fields }, updateMask: { fieldPaths: mask }, currentDocument: { exists: true } });
  }
  if (writes.length) await commitWrites(tok, writes);
  await commitAtomic(tok, [{ update: { name: docName("meta/venueIndex"), fields: {
    provinces: fv(provinces), total: fv(all.length), noCoordinates: fv(noCoord), cellsReady: fv(true), at: fv(new Date()),
  } } }]);
  return { venues: all.length, updated: writes.length, provinces: Object.keys(provinces).length, noCoordinates: noCoord };
}
