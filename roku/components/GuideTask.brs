sub init()
    m.top.functionName = "load"
end sub

function fetchGuide(url as string) as dynamic
    xfer = CreateObject("roUrlTransfer")
    xfer.SetCertificatesFile("common:/certs/ca-bundle.crt")
    xfer.InitClientCertificates()
    xfer.EnableEncodings(true) ' accept gzip
    xfer.RetainBodyOnError(true)
    ' cache-buster so GitHub Pages' CDN gives us the latest build
    sep = "?"
    if Instr(1, url, "?") > 0 then sep = "&"
    xfer.SetUrl(url + sep + "t=" + StrI(CreateObject("roDateTime").AsSeconds()).Trim())
    body = xfer.GetToString()
    if body = invalid or Len(body) < 10 then return invalid
    data = ParseJson(body)
    ' keep a copy for next time / for quick rebuilds (cachefs is cleared only when the Roku needs space)
    if data <> invalid then WriteAsciiFile("cachefs:/guide.json", body)
    return data
end function

sub load()
    url = CreateObject("roAppInfo").GetValue("guide_url")
    m.top.status = "Downloading guide…"
    data = invalid
    fetched = false
    if not m.top.fromCache
        data = fetchGuide(url)
        fetched = (data <> invalid)
    end if
    if data = invalid
        ' fall back to the last copy we saved
        tmp = ReadAsciiFile("cachefs:/guide.json")
        if tmp <> invalid and Len(tmp) > 10 then data = ParseJson(tmp)
        if data = invalid
            m.top.status = "Couldn't reach the guide at " + url + ". Check your internet connection."
            return
        end if
    end if

    now = CreateObject("roDateTime").AsSeconds()
    ' A guide whose listings have (nearly) run out would show channels with no "now"/"next" info.
    ' Say so on screen instead, and let MainScene keep retrying.
    if data.windowEnd <> invalid and data.windowEnd < now + 3600
        updated = CreateObject("roDateTime")
        updated.FromSeconds(data.generated)
        updated.ToLocalTime()
        when = updated.AsDateString("short-month-short-weekday") + " " + StrI(updated.GetHours()).Trim() + ":" + Right("0" + StrI(updated.GetMinutes()).Trim(), 2)
        if fetched
            m.top.status = "Stale: The guide data is out of date (last updated " + when + "). It normally refreshes every 3 hours, so this usually fixes itself soon."
        else
            m.top.status = "Stale: Can't download a new guide from " + url + " and the saved copy is out of date (last updated " + when + "). Check the internet connection."
        end if
        return
    end if

    m.top.status = "Building guide…"
    horizon = now + m.top.hoursAhead * 3600

    favSet = {}
    for each f in m.top.favorites
        favSet[f] = true
    end for

    root = CreateObject("roSGNode", "ContentNode")
    blockIndex = {}   ' category name -> row index of its header
    order = []        ' header row indexes, in order, for « » jumping

    ' --- Favorites block first ---
    favs = []
    for each ch in data.channels
        if favSet.DoesExist(ch.url) then favs.Push(ch)
    end for
    if favs.Count() > 0
        order.Push(root.getChildCount())
        blockIndex["Favorites"] = root.getChildCount()
        addHeader(root, "Favorites")
        for each ch in favs
            addChannel(root, ch, now, horizon, true)
        end for
    end if

    ' --- Everything else, grouped by category ---
    current = ""
    for each ch in data.channels
        if ch.cat <> current
            current = ch.cat
            order.Push(root.getChildCount())
            blockIndex[current] = root.getChildCount()
            addHeader(root, current)
        end if
        addChannel(root, ch, now, horizon, favSet.DoesExist(ch.url))
    end for

    blockIndex["_order"] = order
    m.top.generated = data.generated
    m.top.blockIndex = blockIndex
    m.top.content = root
    m.top.status = "ok"
end sub

sub addHeader(root as object, name as string)
    h = root.createChild("ContentNode")
    h.title = "- " + UCase(name) + " -"
    h.id = "header"
    h.addFields({ isHeader: true, num: "", chname: UCase(name), cat: name, fav: false, src: "", label: "" })
end sub

sub addChannel(root as object, ch as object, now as integer, horizon as integer, isFav as boolean)
    c = root.createChild("ContentNode")
    c.title = StrI(ch.n).Trim() + "  " + ch.name
    c.url = ch.url
    c.hdSmallIconUrl = ch.logo
    c.id = ch.url
    num = StrI(ch.n).Trim()
    star = ""
    if isFav then star = "* "
    c.addFields({ isHeader: false, num: num, chname: ch.name, cat: ch.cat, fav: isFav, src: ch.src, label: star + num })
    for each p in ch.p
        ' p = [start, stop, title, episode, description, year, isMovie]
        if p[1] > now - 1800 and p[0] < horizon
            prog = c.createChild("ContentNode")
            prog.title = p[2]
            prog.playStart = p[0]
            prog.playDuration = p[1] - p[0]
            ' playStart is a 32-bit float on Roku (up to ~1 min off at today's dates); keep the exact
            ' start/end as text for everything we display (see progStart/progEnd in MainScene)
            prog.shortDescriptionLine2 = StrI(p[0]).Trim() + " " + StrI(p[1]).Trim()
            prog.description = p[4]
            prog.shortDescriptionLine1 = p[3]
            prog.releaseDate = p[5]
            if p[6] = 1 then prog.categories = ["Movie"]
        end if
    end for
end sub
