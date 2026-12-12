#import "lib/stp2024.typ"
#show: stp2024.template

#include "Title.typ"

#counter(page).update(2)

#stp2024.full_outline()

= Ход работы

На первом этапе по материалам технического задания лабораторной работе № 2 построены UML-диаграммы предметной области защищённой платформы оперативных коммуникаций. Использованы все 13 нотаций из перечня задания: варианты использования, классы, объекты, пакеты, композитная структура, компоненты, развёртывание, деятельность, последовательность, взаимодействие, обзор взаимодействий, 상태 и временны́е диаграммы. Диаграммы описывают одни и те же объекты: пользователя, устройство, сессию, чат, сообщение, а также взаимодействие клиента, сервера и базы данных.

На втором этапе выполнено моделирование в нотациях семейства IDEF: функциональная модель IDEF0, информационная модель IDEF1, логическая и физическая модель IDEF1X, модель процессов IDEF3, объектная модель IDEF4 и онтология IDEF5. Модель IDEF1X построена из актуального DDL серверной базы, поэтому ключи, связи и типы данных согласованы с схемой из лабораторной работе № 2.

На третьем этапе нотации сравнены по назначению. UML-диаграммы лучше передают структуру программы и поведение объектов, IDEF0 подходит для описания функций и потоков управления, IDEF1 и IDEF1X -- для структуры данных и ключей, IDEF3 -- для последовательности работ, IDEF4 -- для объектного проекта, а IDEF5 -- для понятийного аппарата предметной области. Совместное применение нотаций позволяет согласовать архитектуру, структуру данных и поведение системы.

Диаграммы UML приведены в приложении А, диаграммы IDEF -- в приложении Б.

#pagebreak()

#stp2024.appendix(type:[справочное], title:[UML-диаграммы])[
  #figure(
    image("diagrams/uml-usecase.png", width: 100%),
    caption: [Use Case Diagram (варианты использования)],
  )

  #figure(
    image("diagrams/uml-class.png", width: 100%),
    caption: [Class Diagram (классы)],
  )

  #figure(
    image("diagrams/uml-object.png", width: 100%),
    caption: [Object Diagram (объекты)],
  )

  #figure(
    image("diagrams/uml-package.png", width: 100%),
    caption: [Package Diagram (пакеты)],
  )

  #figure(
    image("diagrams/uml-composite.png", width: 100%),
    caption: [Composite Structure Diagram (композитная структура)],
  )

  #figure(
    image("diagrams/uml-component.png", width: 100%),
    caption: [Component Diagram (компоненты)],
  )

  #figure(
    image("diagrams/uml-deployment.png", width: 100%),
    caption: [Deployment Diagram (развёртывание)],
  )

  #figure(
    image("diagrams/uml-activity.png", width: 100%),
    caption: [Activity Diagram (деятельность)],
  )

  #figure(
    image("diagrams/uml-sequence.png", width: 100%),
    caption: [Sequence Diagram (последовательность)],
  )

  #figure(
    image("diagrams/uml-communication.png", width: 100%),
    caption: [Communication Diagram (взаимодействие)],
  )

  #figure(
    image("diagrams/uml-interaction.png", width: 100%),
    caption: [Interaction Overview Diagram (обзор взаимодействий)],
  )

  #figure(
    image("diagrams/uml-state.png", width: 100%),
    caption: [State Machine Diagram (состояния)],
  )

  #figure(
    image("diagrams/uml-timing.png", width: 100%),
    caption: [Timing Diagram (временны́е диаграммы)],
  )

]

#pagebreak()

#stp2024.appendix(type:[справочное], title:[IDEF-диаграммы])[
  #figure(
    image("diagrams/idef0.png", width: 100%),
    caption: [IDEF0: функциональная модель],
  )

  #figure(
    image("diagrams/idef1.png", width: 100%),
    caption: [IDEF1: информационная модель],
  )

  #figure(
    image("diagrams/idef1x.png", width: 100%),
    caption: [IDEF1X: логическая и физическая модель],
  )

  #figure(
    image("diagrams/idef3.png", width: 100%),
    caption: [IDEF3: процессы и логические связки],
  )

  #figure(
    image("diagrams/idef4.png", width: 100%),
    caption: [IDEF4: объектная модель],
  )

  #figure(
    image("diagrams/idef5.png", width: 100%),
    caption: [IDEF5: онтология предметной области],
  )

]
