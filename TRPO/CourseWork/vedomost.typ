// Ведомость курсового проекта (по примеру examples/listOfDocuments).
#import "/lib/stp2024.typ"

#let main-table-conf = (
  documents: (
    (section-title: "Текстовые документы"),
    (
      code: "БГУИР КП 6-05-0612-02 013 ПЗ",
      name-lines: ("Пояснительная записка",),
      note: "74 с.",
    ),
    (section-title: "Графические документы"),
    (
      code: "БГУИР.05061202.013.01",
      name-lines: ("Схема базы данных",),
      note: "Формат А4",
    ),
    (
      code: "БГУИР.05061202.013.02",
      name-lines: ("UML usecase диаграмма",),
      note: "Формат А4",
    ),
    (
      code: "БГУИР.05061202.013.03",
      name-lines: ("Схема алгоритма обработки данных",),
      note: "Формат А4",
    ),
  ),
)

#let left-table-conf = (
  left-doc-number: "БГУИР КП 6-05-0612-02 013 ПЗ",
)

#let footer-table-conf = (
  doc-number: "БГУИР КП 6-05-0612-02 013 ПЗ",
  title: (
    "Проектирование базы данных",
    "для защищённой платформы",
    "оперативных коммуникаций",
  ),
  doc-type: "Ведомость курсового проекта",
  developer: "Поддерегин",
  reviewer: "Новицкая",
  norm-control: "Новицкая",
  approver: "Сиротко",
  lit: "Т",
  current-page: "74",
  total-pages: "74",
  department: "Кафедра информатики",
  group: "353505",
)

#stp2024.list_of_documents(
  main-table-config: main-table-conf,
  left-table-config: left-table-conf,
  footer-table-config: footer-table-conf,
  font: "Arial",
)
