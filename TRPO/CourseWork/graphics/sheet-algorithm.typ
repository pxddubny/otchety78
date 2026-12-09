// Графическое приложение «Схема алгоритма обработки данных».
// Три PNG-листа компонуются в один чертёж А4 с одной рамкой и основной надписью.
// SVG не используется.
#import "config.typ": framed-sheet

// Общий масштаб подобран так, чтобы листы 1 и 2 поместились рядом по ширине.
#let scale = 0.604
#let w1 = 159.34mm * scale
#let w2 = 137.25mm * scale
#let w3 = 139.19mm * scale
#let h2 = 227.58mm * scale
#let h3 = 88.73mm * scale
#let top-gap = 18.5mm
#let col-gap = 2mm
#let row-gap = 4mm

#framed-sheet(
  "БГУИР.05061202.013.03",
  "Схема алгоритма обработки данных (отправка сообщения)",
  "Схема алгоритма",
  block(width: 185mm, height: 232mm, inset: 0mm)[
    #place(
      top + left,
      dx: 0mm,
      dy: top-gap,
      image("out/send-message-sheet1.png", width: w1),
    )
    #place(
      top + left,
      dx: w1 + col-gap,
      dy: top-gap,
      image("out/send-message-sheet2.png", width: w2),
    )
    #place(
      top + left,
      dx: (185mm - w3) / 2,
      dy: top-gap + h2 + row-gap,
      image("out/send-message-sheet3.png", width: w3),
    )
  ],
  current-page: "1",
  total-pages: "1",
  anchor: top + center,
)
