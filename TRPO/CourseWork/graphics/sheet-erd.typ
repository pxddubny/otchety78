// Плакат А3: лицевая сторона -- ERD, обратная -- только основная надпись.
// Внешней рамки нет; используется PNG-версия схемы.
#import "config.typ": poster-back

// Лицевая сторона.
#set page(paper: "a3", flipped: true, margin: 0mm)
#place(center + horizon, image("zpok-db/diagrams/server-erd.png", width: 400mm))
#pagebreak(weak: true)

// Обратная сторона: таблица основной надписи без рамки.
#poster-back(
  "БГУИР.05061202.013.01",
  "Схема базы данных защищённой платформы оперативных коммуникаций",
  "Схема данных",
  paper: "a3",
  flipped: true,
  caption-left: true,
)
