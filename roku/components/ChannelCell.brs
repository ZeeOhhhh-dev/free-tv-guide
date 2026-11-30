sub init()
  m.bg = m.top.findNode("bg")
  m.hbg = m.top.findNode("hbg")
  m.hline = m.top.findNode("hline")
  m.num = m.top.findNode("num")
  m.logo = m.top.findNode("logo")
  m.name = m.top.findNode("name")
  m.head = m.top.findNode("head")
  m.top.width = 365
  m.top.height = 66
end sub

sub layout()
  w = m.top.width : h = m.top.height
  if w = 0 or h = 0 then return
  m.bg.width = w - 4 : m.bg.height = h - 4
  m.hbg.width = w - 4 : m.hbg.height = h - 4
  m.hline.width = w - 4 : m.hline.height = 2 : m.hline.translation = [0, h - 4]
  ' tight layout: number | logo | name  (column is 365px wide)
  m.num.height = h : m.num.translation = [12, 0] : m.num.width = 62
  m.logo.height = h - 22 : m.logo.width = 80
  m.logo.translation = [72, 11]
  lx = 72 + m.logo.width + 10
  m.name.translation = [lx, 0] : m.name.height = h : m.name.width = w - lx - 10
  m.head.width = w - 28 : m.head.height = h : m.head.translation = [16, 0]
end sub

sub onContent()
  c = m.top.content
  if c = invalid then return
  if c.isHeader = true
    ' category divider row, e.g.  // MOVIES
    m.head.text = UCase(c.cat)
    m.head.visible = true : m.hbg.visible = true : m.hline.visible = true
    m.num.visible = false : m.logo.visible = false : m.name.visible = false : m.bg.visible = false
  else
    m.head.visible = false : m.hbg.visible = false : m.hline.visible = false
    m.num.visible = true : m.logo.visible = true : m.name.visible = true : m.bg.visible = true
    m.num.text = c.label
    m.logo.uri = c.hdSmallIconUrl
    m.name.text = c.chname
    if c.fav = true then m.num.color = "0xFFC828FF" else m.num.color = "0x5DBB7EFF"
  end if
  layout()
end sub
