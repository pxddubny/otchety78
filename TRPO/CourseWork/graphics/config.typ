// Общая основная надпись графического материала ЗПОК (СТП БГУИР 01-2024, п. 3.1.4).
#import "lib/stp2024.typ"

#let sheet-config(number, title, doc-type, total-pages: "1") = (
  doc-number: number,
  title: (title,),
  doc-type: doc-type,
  developer: "Поддерегин",
  reviewer: "Новицкая",
  norm-control: "Новицкая",
  approver: "Сиротко",
  lit: "Т",
  current-page: "1",
  total-pages: total-pages,
  department-group: "Кафедра информатики, гр. 353505",
)

#let framed-sheet(number, title, doc-type, body, flipped: false, dy: 0mm) = stp2024.frame(
  paper: "a4",
  flipped: flipped,
  type: "a",
  config: sheet-config(number, title, doc-type),
)[
  #place(center + horizon, dy: dy, body)
]
