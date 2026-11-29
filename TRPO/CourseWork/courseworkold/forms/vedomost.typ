// Ведомость курсового проекта (по примеру examples/listOfDocuments).
#import "/lib/stp2024.typ"

// Номер на ведомости не печатается (как на титульном листе).
#set page(numbering: none)

#let main-table-conf = (
  documents: (
    (section-title: "Текстовые документы"),
    (
      code: "БГУИР КП 6-05-0612-02 013 ПЗ",
      name-lines: ("Пояснительная", "записка"),
      note: "54 с.",
    ),
    (section-title: "Графические документы"),
    (
      code: "БГУИР.05061202.013.01",
      name-lines: ("Схема базы", "данных"),
      note: "1 л., А4",
    ),
    (
      code: "БГУИР.05061202.013.02",
      name-lines: ("UML usecase", "диаграмма"),
      note: "1 л., А4",
    ),
    (
      code: "БГУИР.05061202.013.03",
      name-lines: ("Схема алгоритма", "обработки данных"),
      note: "1 л., А4",
    ),
  ),
)

#let left-table-conf = (
  left-doc-number: "05061202.013",
)

#let footer-table-conf = (
  doc-number: "БГУИР КП 6-05-0612-02 013 ПЗ",
  title: (
    "Проектирование базы данных",
    "для защищённой платформы",
  ),
  doc-type: "Ведомость курсового проекта",
  developer: "Поддерегин",
  reviewer: "Новицкая",
  norm-control: "Новицкая",
  approver: "Сиротко",
  lit: "Т",
  current-page: "54",
  total-pages: "54",
  department: "Кафедра информатики",
  group: "353505",
)

#stp2024.list_of_documents(
  main-table-config: main-table-conf,
  left-table-config: left-table-conf,
  footer-table-config: footer-table-conf,
  font: "Arial",
)
