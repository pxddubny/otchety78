// Общая основная надпись графического материала ЗПОК (СТП БГУИР 01-2024, п. 3.1.4).
// Шрифт основной надписи -- GOST type B из bsuir_typst/fonts.
#import "lib/stp2024.typ"

#let sheet-config(number, title, doc-type, current-page: "1", total-pages: "1") = (
  doc-number: number,
  title: (title,),
  doc-type: doc-type,
  developer: "Поддерегин",
  reviewer: "Новицкая",
  norm-control: "Новицкая",
  approver: "Сиротко",
  lit: "Т",
  current-page: current-page,
  total-pages: total-pages,
  department-group: "Кафедра информатики, гр. 353505",
)

#let framed-sheet(
  number,
  title,
  doc-type,
  body,
  flipped: false,
  dy: 0mm,
  current-page: "1",
  total-pages: "1",
  anchor: center + horizon,
  font: "GOST type B",
) = stp2024.frame(
  paper: "a4",
  flipped: flipped,
  type: "a",
  font: font,
  config: sheet-config(
    number,
    title,
    doc-type,
    current-page: current-page,
    total-pages: total-pages,
  ),
)[
  #place(anchor, dy: dy, body)
]

// Обратная сторона плаката: только основная надпись, без внешней рамки.
#let poster-back(
  number,
  title,
  doc-type,
  paper: "a4",
  flipped: false,
  caption-left: false,
  current-page: "1",
  total-pages: "1",
  font: "GOST type B",
) = stp2024.frame(
  paper: paper,
  flipped: flipped,
  type: "a",
  stroke: 0pt,
  caption_left: caption-left,
  font: font,
  config: sheet-config(
    number,
    title,
    doc-type,
    current-page: current-page,
    total-pages: total-pages,
  ),
)[]
