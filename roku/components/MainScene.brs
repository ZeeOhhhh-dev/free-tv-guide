' Free TV Guide - main screen: cable-style grid guide + live preview + full-screen player.
' Built for the basic Roku remote: D-pad, OK, Back, Home, Replay, *, Rewind, Play/Pause, Fast-forward.
'
' GUIDE                                     WATCHING (full screen)
'  D-pad       move; preview follows       Up/Down      channel up/down
'  OK          watch full screen           Left/Replay  last channel (recall)
'  Play/Pause  full screen on preview      Right / OK   show/hide info banner
'  << / >>     previous/next category      << / >>      first channel of prev/next category
'  Replay      jump back to "now"          Play/Pause   pause/resume
'  *           add/remove favorite         *            add/remove favorite
'  Back x2     exit                        Back         back to the guide (keeps playing in preview)


sub init()
    ' preview box (orange) and top edge of the guide (yellow)
    m.PREVIEW_X = 1295 : m.PREVIEW_Y = 4 : m.PREVIEW_W = 619 : m.PREVIEW_H = 348   ' exactly 16:9 so the picture fills it
    m.GRID_TOP = 358      ' top of the time bar (just below the info panel)
    m.TIMEBAR_H = 75      ' height of the TimeGrid time bar (measured)
    m.grid = m.top.findNode("grid")
    m.guide = m.top.findNode("guide")
    m.video = m.top.findNode("video")
    m.banner = m.top.findNode("banner")
    m.loading = m.top.findNode("loading")
    m.loadingText = m.top.findNode("loadingText")
    m.liveTag = m.top.findNode("liveTag")
    m.previewStatus = m.top.findNode("previewStatus")

    m.infoTitle = m.top.findNode("infoTitle")
    m.infoMeta = m.top.findNode("infoMeta")
    m.infoDesc = m.top.findNode("infoDesc")
    m.infoLogo = m.top.findNode("infoLogo")
    m.infoChannel = m.top.findNode("infoChannel")
    m.clock = m.top.findNode("clock")


    m.bLogo = m.top.findNode("bLogo")
    m.bChannel = m.top.findNode("bChannel")
    m.bNow = m.top.findNode("bNow")
    m.bNowDesc = m.top.findNode("bNowDesc")
    m.bNext = m.top.findNode("bNext")

    m.toast = m.top.findNode("toast")
    m.toastText = m.top.findNode("toastText")

    m.grid.observeField("programFocusedDetails", "onProgramFocused")
    m.grid.observeField("programSelected", "onProgramSelected")
    m.grid.observeField("channelFocused", "onChannelFocused")
    m.video.observeField("state", "onVideoState")

    m.bannerTimer = m.top.findNode("bannerTimer")
    m.bannerTimer.observeField("fire", "hideBanner")
    m.toastTimer = m.top.findNode("toastTimer")
    m.toastTimer.observeField("fire", "hideToast")
    m.infoTimer = m.top.findNode("infoTimer")
    m.infoTimer.observeField("fire", "onInfoTimer")
    m.pendRow = 1
    m.pendProg = 0
    m.previewTimer = m.top.findNode("previewTimer")
    m.previewTimer.observeField("fire", "onPreviewTimer")
    m.placeTimer = m.top.findNode("placeTimer")
    m.placeTimer.observeField("fire", "placeGrid")
    m.clockTimer = m.top.findNode("clockTimer")
    m.clockTimer.observeField("fire", "updateClock")
    m.clockTimer.control = "start"
    m.refreshTimer = m.top.findNode("refreshTimer")
    m.refreshTimer.observeField("fire", "onRefresh")
    m.refreshTimer.control = "start"

    m.favorites = loadFavorites()
    m.mode = "guide"          ' "guide" or "full"
    m.playingUrl = ""         ' stream currently loaded in the Video node (preview or full screen)
    m.watchUrl = ""           ' last channel watched full screen
    m.lastUrl = ""            ' the one before that, for recall
    m.focusRow = 1
    m.blockOrder = []
    m.backArmedAt = 0
    m.placed = false

    ' time bar: program area starts after the channel column (grid x + 420 + 6 gap); refined in placeGrid
    m.dateLabel = m.top.findNode("dateLabel")
    m.timeLabels = [m.top.findNode("tl0"), m.top.findNode("tl1"), m.top.findNode("tl2"), m.top.findNode("tl3")]
    m.progX = 450
    m.progW = 1494
    m.grid.observeField("leftEdgeTargetTime", "updateTimeLabels")
    updateClock()
    loadGuide(false, "")
end sub

' ---------------- loading ----------------

sub loadGuide(fromCache as boolean, keepUrl as string)
    m.keepUrl = keepUrl
    if m.grid.content = invalid
        m.loading.visible = true
        m.loadingText.text = "Loading guide…"
    end if
    m.task = CreateObject("roSGNode", "GuideTask")
    m.task.favorites = m.favorites
    m.task.fromCache = fromCache
    m.task.observeField("status", "onTaskStatus")
    m.task.control = "run"
end sub

sub onTaskStatus()
    s = m.task.status
    if s = "ok"
        applyContent(m.task.content, m.task.blockIndex)
    else if Left(s, 5) = "Could"
        if m.grid.content = invalid
            m.loading.visible = true
            m.loadingText.text = s + Chr(10) + Chr(10) + "Retrying in 30 seconds…"
            startRetry(30)
        end if
    else if Left(s, 6) = "Stale:"
        ' the only guide we have has no current listings: say so (over any old grid) and keep retrying
        if m.mode = "guide"
            m.loading.visible = true
            m.loadingText.text = Mid(s, 8) + Chr(10) + Chr(10) + "Trying again every minute…"
        end if
        startRetry(60)
    else if m.grid.content = invalid
        m.loadingText.text = s
    end if
end sub

sub startRetry(seconds as integer)
    if m.retry = invalid
        m.retry = CreateObject("roSGNode", "Timer")
        m.retry.observeField("fire", "onRefresh")
    end if
    m.retry.duration = seconds
    m.retry.control = "stop"
    m.retry.control = "start"
end sub

sub applyContent(content as object, blockIndex as object)
    now = CreateObject("roDateTime").AsSeconds()
    half = now - (now mod 1800)
    m.grid.contentStartTime = half - 3600
    m.grid.content = content
    m.blockOrder = blockIndex["_order"]

    ' keep the same channel focused after a refresh / favorite toggle
    row = firstChannelRow()
    if m.keepUrl <> invalid and m.keepUrl <> ""
        idx = findRowByUrl(m.keepUrl)
        if idx >= 0 then row = idx
    end if
    m.grid.jumpToChannel = row
    setLeftEdge(half)
    m.focusRow = row
    showInfo(row, currentProgramIndex(row))

    m.loading.visible = false
    if m.mode = "guide" then m.grid.setFocus(true)
    if not m.placed then placeGrid()
end sub

' Fixed layout, measured on the Roku (sgnodes): the TimeGrid draws its 75px time bar ABOVE its
' translation, rows (78px each) start AT the translation, program area starts after the 420px
' channel column + 6px gap. Our own date/time labels are drawn over that time bar.
sub placeGrid()
    t = m.grid.translation
    m.grid.translation = [t[0], m.GRID_TOP + m.TIMEBAR_H]
    barY = m.GRID_TOP
    for each lbl in m.timeLabels
        lbl.translation = [lbl.translation[0], barY]
        lbl.height = m.TIMEBAR_H
    end for
    m.dateLabel.translation = [m.dateLabel.translation[0], barY]
    m.dateLabel.height = m.TIMEBAR_H
    m.progX = t[0] + m.grid.channelInfoWidth + m.grid.infoGridGap
    m.progW = 1920 + t[0] - m.progX
    m.placed = true
    updateTimeLabels()
end sub

sub onRefresh()
    keep = ""
    ch = rowNode(m.focusRow)
    if ch <> invalid then keep = ch.url
    loadGuide(false, keep)
end sub

' ---------------- top sections ----------------

sub onChannelFocused()
    m.focusRow = m.grid.channelFocused
end sub

' Called on every remote move. Kept cheap on purpose (smooth scrolling on HD sticks):
' the info panel is redrawn once the highlight settles (infoTimer), and a preview of a
' channel you just left is stopped at once so video decoding does not compete with scrolling.
sub onProgramFocused()
    d = m.grid.programFocusedDetails
    if d = invalid then return
    m.focusRow = d.focusChannelIndex
    m.pendRow = d.focusChannelIndex
    m.pendProg = d.focusIndex
    if m.mode = "guide" and m.playingUrl <> ""
        ch = rowNode(m.focusRow)
        if ch = invalid or ch.isHeader = true or ch.url <> m.playingUrl then stopPreview()
    end if
    m.previewTimer.control = "stop"
    m.infoTimer.control = "stop"
    m.infoTimer.control = "start"
end sub

sub onInfoTimer()
    showInfo(m.pendRow, m.pendProg)
end sub

sub stopPreview()
    m.video.control = "stop"
    m.video.visible = false
    m.liveTag.visible = false
    m.playingUrl = ""
end sub

sub showInfo(row as integer, progIdx as integer)
    ch = rowNode(row)
    if ch = invalid then return
    if ch.isHeader = true
        m.infoChannel.text = ""
        m.infoTitle.text = ch.cat
        m.infoMeta.text = "Press  >>  for the next category,  <<  for the previous one"
        m.infoDesc.text = ""
        showNetwork(invalid)
        return
    end if

    ' GREEN: program
    m.infoChannel.text = ch.num + "   " + ch.chname + "     ·     " + ch.cat + "     ·     " + ch.src
    p = invalid
    if progIdx >= 0 and progIdx < ch.getChildCount() then p = ch.getChild(progIdx)
    if p = invalid
        m.infoTitle.text = ch.chname
        m.infoMeta.text = ""
        m.infoDesc.text = ""
    else
        m.infoTitle.text = p.title
        m.infoMeta.text = programMeta(p)
        m.infoDesc.text = p.description
    end if

    ' (service is shown in the channel line above)
    showNetwork(ch)

    ' ORANGE: preview follows the highlighted channel after a short pause
    if m.mode = "guide"
        if ch.url <> m.playingUrl
            if m.infoLogo.uri <> ch.hdSmallIconUrl then m.infoLogo.uri = ch.hdSmallIconUrl
            m.previewStatus.text = "Loading preview…"
            m.previewTimer.control = "stop"
            m.previewTimer.control = "start"
        end if
    end if
end sub

sub showNetwork(ch as dynamic)
    ' (the separate service box was removed; the service is shown in the channel line)
end sub

function programMeta(p as object) as string
    now = CreateObject("roDateTime").AsSeconds()
    ps = progStart(p)
    pe = progEnd(p)
    s = fmtTime(ps) + " – " + fmtTime(pe)
    if ps <= now and pe > now
        minsLeft = (pe - now) \ 60
        s = s + "  ·  " + StrI(minsLeft).Trim() + " min left"
    end if
    if p.categories <> invalid and p.categories.Count() > 0 then s = s + "  ·  Movie"
    if p.releaseDate <> invalid and p.releaseDate <> "" then s = s + "  ·  " + p.releaseDate
    if p.shortDescriptionLine1 <> invalid and p.shortDescriptionLine1 <> "" then s = s + "  ·  " + p.shortDescriptionLine1
    return s
end function

' ---------------- streams ----------------

sub startStream(url as string)
    if url = m.playingUrl and m.video.state <> "error" and m.video.state <> "finished" then return
    ch = rowNode(findRowByUrl(url))
    if ch = invalid then return
    m.playingUrl = url
    v = CreateObject("roSGNode", "ContentNode")
    v.url = ch.url
    v.title = ch.chname
    v.streamFormat = "hls"
    v.live = true
    m.video.content = v
    m.video.control = "play"
    m.video.visible = true
end sub

sub onPreviewTimer()
    if m.mode <> "guide" then return
    ch = rowNode(m.focusRow)
    if ch = invalid or ch.isHeader = true then return
    placeVideoInPreview()
    startStream(ch.url)
end sub

sub placeVideoInPreview()
    m.video.translation = [m.PREVIEW_X, m.PREVIEW_Y]
    m.video.width = m.PREVIEW_W
    m.video.height = m.PREVIEW_H
    m.liveTag.translation = [m.PREVIEW_X + 12, m.PREVIEW_Y + 12]
end sub

' watch a channel full screen (reuses the preview stream if it is the same channel)
sub playFull(url as string)
    if url = "" then return
    if m.watchUrl <> "" and m.watchUrl <> url then m.lastUrl = m.watchUrl
    m.watchUrl = url
    m.previewTimer.control = "stop"
    startStream(url)
    m.mode = "full"
    m.video.translation = [0, 0]
    m.video.width = 1920
    m.video.height = 1080
    m.liveTag.visible = false
    m.guide.visible = false
    m.video.setFocus(true)
    showBanner()
end sub

' Back while watching: guide comes up, the channel keeps playing in the preview box
sub goGuide()
    m.mode = "guide"
    m.banner.visible = false
    m.guide.visible = true
    placeVideoInPreview()
    m.liveTag.visible = (m.video.state = "playing")
    row = findRowByUrl(m.watchUrl)
    if row >= 0
        m.grid.jumpToChannel = row
        m.focusRow = row
        showInfo(row, currentProgramIndex(row))
    end if
    now = CreateObject("roDateTime").AsSeconds()
    setLeftEdge(now - (now mod 1800))
    m.grid.setFocus(true)
end sub

sub channelStep(dir as integer)
    total = m.grid.content.getChildCount()
    row = findRowByUrl(m.watchUrl)
    for i = 1 to total
        row = row + dir
        if row >= total then row = 0
        if row < 0 then row = total - 1
        ch = rowNode(row)
        if ch <> invalid and ch.isHeader <> true then
            playFull(ch.url)
            return
        end if
    end for
end sub

sub recallLast()
    if m.lastUrl = "" or findRowByUrl(m.lastUrl) < 0
        toast("No previous channel yet")
        return
    end if
    playFull(m.lastUrl)
end sub

sub categoryStep(dir as integer)
    row = nextBlockRow(findRowByUrl(m.watchUrl), dir)
    ch = rowNode(row)
    if ch <> invalid and ch.isHeader <> true then playFull(ch.url)
end sub

sub togglePause()
    if m.video.state = "paused"
        m.video.control = "resume"
        toast("Playing")
    else
        m.video.control = "pause"
        toast("Paused  -  press Play/Pause to resume")
    end if
end sub

sub onVideoState()
    st = m.video.state
    m.liveTag.visible = (st = "playing" and m.mode = "guide")
    if m.mode = "guide"
        if st = "playing"
            m.previewStatus.text = ""
        else if st = "buffering"
            m.previewStatus.text = "Loading preview…"
        else if st = "error"
            m.video.visible = false
            m.previewStatus.text = "Preview not available for this channel"
        end if
    else if st = "error"
        m.bNow.text = "This channel isn't available right now."
        m.bNowDesc.text = "Press Up/Down to change channels or Back for the guide."
        m.bNext.text = ""
        m.banner.visible = true
        m.bannerTimer.control = "stop"
    end if
end sub

sub showBanner()
    row = findRowByUrl(m.watchUrl)
    ch = rowNode(row)
    if ch = invalid then return
    m.bLogo.uri = ch.hdSmallIconUrl
    m.bChannel.text = ch.num + "   " + ch.chname + "      " + ch.cat + "  ·  " + ch.src
    i = currentProgramIndex(row)
    if i >= 0
        p = ch.getChild(i)
        m.bNow.text = p.title
        m.bNowDesc.text = programMeta(p)
        if i + 1 < ch.getChildCount()
            n = ch.getChild(i + 1)
            m.bNext.text = "Next at " + fmtTime(progStart(n)) + ":  " + n.title
        else
            m.bNext.text = ""
        end if
    else
        m.bNow.text = ch.chname
        m.bNowDesc.text = ""
        m.bNext.text = ""
    end if
    m.banner.visible = true
    m.bannerTimer.control = "stop"
    m.bannerTimer.control = "start"
end sub

sub hideBanner()
    m.banner.visible = false
end sub

sub toast(msg as string)
    m.toastText.text = msg
    m.toast.visible = true
    m.toastTimer.control = "stop"
    m.toastTimer.control = "start"
end sub

sub hideToast()
    m.toast.visible = false
end sub

' ---------------- favorites ----------------

function loadFavorites() as object
    sec = CreateObject("roRegistrySection", "freetv")
    if sec.Exists("favorites")
        a = ParseJson(sec.Read("favorites"))
        if a <> invalid then return a
    end if
    return []
end function

sub toggleFavorite(url as string)
    ch = rowNode(findRowByUrl(url))
    if ch = invalid or ch.isHeader = true then return
    out = []
    found = false
    for each f in m.favorites
        if f = url then found = true else out.Push(f)
    end for
    if found
        toast("Removed " + ch.chname + " from Favorites")
    else
        out.Push(url)
        toast("Added " + ch.chname + " to Favorites")
    end if
    m.favorites = out
    sec = CreateObject("roRegistrySection", "freetv")
    sec.Write("favorites", FormatJson(out))
    sec.Flush()
    loadGuide(true, url)
end sub

' ---------------- remote ----------------

function onKeyEvent(key as string, press as boolean) as boolean
    if not press then return false

    if m.mode = "full"
        if key = "back"
            goGuide()
        else if key = "up"
            channelStep(-1)
        else if key = "down"
            channelStep(1)
        else if key = "left" or key = "replay"
            recallLast()
        else if key = "right" or key = "OK"
            if m.banner.visible then hideBanner() else showBanner()
        else if key = "rewind"
            categoryStep(-1)
        else if key = "fastforward"
            categoryStep(1)
        else if key = "play"
            togglePause()
        else if key = "options"
            toggleFavorite(m.watchUrl)
        else
            return false
        end if
        return true
    end if

    ' ---- guide ----
    if m.grid.content = invalid then return false
    if key = "back"
        now = CreateObject("roDateTime").AsSeconds()
        if now - m.backArmedAt <= 3
            m.video.control = "stop"
            m.top.exitApp = true
            return true
        end if
        m.backArmedAt = now
        toast("Press Back again to exit")
        return true
    else if key = "options"
        ch = rowNode(m.focusRow)
        if ch <> invalid and ch.isHeader <> true then toggleFavorite(ch.url)
        return true
    else if key = "fastforward"
        jumpBlock(1)
        return true
    else if key = "rewind"
        jumpBlock(-1)
        return true
    else if key = "replay"
        now = CreateObject("roDateTime").AsSeconds()
        setLeftEdge(now - (now mod 1800))
        toast("Back to now")
        return true
    else if key = "play"
        ch = rowNode(m.focusRow)
        if ch <> invalid and ch.isHeader <> true then playFull(ch.url)
        return true
    end if
    return false
end function

sub onProgramSelected()
    ch = rowNode(m.grid.channelFocused)
    if ch = invalid or ch.isHeader = true then return
    playFull(ch.url)
end sub

' row of the first channel in the previous/next category, starting from `fromRow`
function nextBlockRow(fromRow as integer, dir as integer) as integer
    if m.blockOrder = invalid or m.blockOrder.Count() = 0 then return fromRow
    target = -1
    if dir > 0
        for each h in m.blockOrder
            if h > fromRow then
                target = h
                exit for
            end if
        end for
        if target < 0 then target = m.blockOrder[0]
    else
        for i = m.blockOrder.Count() - 1 to 0 step -1
            h = m.blockOrder[i]
            if h < fromRow - 1 then
                target = h
                exit for
            end if
        end for
        if target < 0 then target = m.blockOrder[m.blockOrder.Count() - 1]
    end if
    return target + 1
end function

sub jumpBlock(dir as integer)
    row = nextBlockRow(m.focusRow, dir)
    m.grid.jumpToChannel = row
    m.focusRow = row
    showInfo(row, currentProgramIndex(row))
    ch = rowNode(row)
    if ch <> invalid then toast(ch.cat)
end sub

' ---------------- helpers ----------------

function rowNode(row as integer) as dynamic
    c = m.grid.content
    if c = invalid or row < 0 or row >= c.getChildCount() then return invalid
    return c.getChild(row)
end function

function firstChannelRow() as integer
    c = m.grid.content
    for i = 0 to c.getChildCount() - 1
        if c.getChild(i).isHeader <> true then return i
    end for
    return 0
end function

function findRowByUrl(url as string) as integer
    c = m.grid.content
    if c = invalid or url = "" then return -1
    for i = 0 to c.getChildCount() - 1
        n = c.getChild(i)
        if n.isHeader <> true and n.url = url then return i
    end for
    return -1
end function

function currentProgramIndex(row as integer) as integer
    ch = rowNode(row)
    if ch = invalid then return -1
    now = CreateObject("roDateTime").AsSeconds()
    for i = 0 to ch.getChildCount() - 1
        p = ch.getChild(i)
        if progStart(p) <= now and progEnd(p) > now then return i
    end for
    if ch.getChildCount() > 0 then return 0
    return -1
end function

function fmtTime(secs as dynamic) as string
    d = CreateObject("roDateTime")
    d.FromSeconds(Int(secs))
    d.ToLocalTime()
    h = d.GetHours()
    mi = d.GetMinutes()
    ampm = "AM"
    if h >= 12 then ampm = "PM"
    h = h mod 12
    if h = 0 then h = 12
    mm = StrI(mi).Trim()
    if mi < 10 then mm = "0" + mm
    return StrI(h).Trim() + ":" + mm + " " + ampm
end function

sub setLeftEdge(sec as integer)
    m.leftEdgeSec = sec
    m.grid.leftEdgeTargetTime = sec
end sub

' exact program start/end in seconds, from the text copy GuideTask stores (playStart is a lossy float)
function progStart(p as object) as integer
    s = p.shortDescriptionLine2
    if s <> invalid and s <> "" then return s.Split(" ")[0].ToInt()
    return Int(p.playStart)
end function

function progEnd(p as object) as integer
    s = p.shortDescriptionLine2
    if s <> invalid and s <> "" then return s.Split(" ")[1].ToInt()
    return Int(p.playStart + p.playDuration)
end function

sub updateClock()
    now = CreateObject("roDateTime")
    m.clock.text = fmtTime(now.AsSeconds())
    updateTimeLabels()
end sub

' Draws the half-hour labels over the grid's time bar and the day/date over the channel column.
sub updateTimeLabels()
    if m.timeLabels = invalid then return
    ' The grid's leftEdgeTargetTime is a 32-bit float (about +/-1 min off at today's dates), so we
    ' keep the exact left edge ourselves (setLeftEdge) and only use the float to see how many
    ' half-hour steps the grid scrolled - its error is far smaller than one step.
    now = CreateObject("roDateTime").AsSeconds()
    if m.leftEdgeSec = invalid then m.leftEdgeSec = now - (now mod 1800)
    f = m.grid.leftEdgeTargetTime
    if type(f) = "roDateTime" then f = f.AsSeconds()
    if f <> invalid and f <> 0
        steps = Int((f - m.leftEdgeSec) / 1800 + 0.5)
        m.leftEdgeSec = m.leftEdgeSec + steps * 1800
    end if
    t0 = m.leftEdgeSec
    first = t0
    dur = m.grid.duration
    if dur = invalid or dur <= 0 then dur = 5400
    for i = 0 to m.timeLabels.Count() - 1
        t = first + i * 1800
        lbl = m.timeLabels[i]
        x = m.progX + (t - t0) * m.progW / dur + 21
        lbl.translation = [x, lbl.translation[1]]
        lbl.text = LCase(fmtTime(t))
        lbl.visible = (x < 1800)
    end for
    d = CreateObject("roDateTime")
    d.FromSeconds(t0)
    d.ToLocalTime()
    days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    m.dateLabel.text = days[d.GetDayOfWeek()] + ", " + months[d.GetMonth() - 1] + " " + StrI(d.GetDayOfMonth()).Trim()
end sub
