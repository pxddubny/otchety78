// Блок-схемы алгоритмов обработки данных ЗПОК.
#let seg(x1, y1, x2, y2) = place(
  top + left, dx: x1 * 1mm, dy: y1 * 1mm,
  line(start: (0mm, 0mm), end: ((x2 - x1) * 1mm, (y2 - y1) * 1mm),
       stroke: 0.55pt + rgb("#555555")),
)

#let step(x, y, w, h, txt) = place(
  top + left, dx: x * 1mm, dy: y * 1mm,
  rect(width: w * 1mm, height: h * 1mm, stroke: 0.6pt,
       fill: rgb("#f6f8fa"))[
    #set text(size: 6.3pt, font: "Times New Roman", hyphenate: false)
    #set par(justify: false, leading: 0.85em, first-line-indent: 0pt)
    #align(center + horizon)[#txt]
  ],
)

#let decision(x, y, w, h, txt) = {
  place(top + left, dx: x * 1mm, dy: y * 1mm,
    polygon((0mm, 0mm), (w / 2 * 1mm, 0mm), (w * 1mm, h / 2 * 1mm),
            (w / 2 * 1mm, h * 1mm), (0mm, h / 2 * 1mm),
            stroke: 0.6pt, fill: rgb("#f6f8fa")))
  place(top + left, dx: (x + w * 0.16) * 1mm, dy: (y + h * 0.24) * 1mm,
    box(width: w * 0.68 * 1mm,
      text(size: 6.1pt, font: "Times New Roman")[#align(center)[#txt]]))
}

#let note(x, y, txt) = place(
  top + left, dx: x * 1mm, dy: y * 1mm,
  box(width: 18mm, text(size: 6pt, font: "Times New Roman")[#align(center)[#txt]]),
)

// Регистрация по приглашению
#let registration-flow() = block(width: 165mm, height: 72mm)[
  #set text(font: "Times New Roman", size: 7pt)
  #step(2, 4, 28, 16, [Заявка по ссылке-приглашению])
  #decision(36, 1, 32, 22, [Приглашение активно, лимит не исчерпан?])
  #step(74, 4, 28, 16, [INSERT users (pending) и registration_requests])
  #step(108, 4, 28, 16, [Уведомление администраторам])
  #decision(108, 32, 32, 22, [Решение администратора одобрено?])
  #step(74, 35, 28, 16, [Отклонение: state=rejected, причина])
  #step(36, 35, 32, 16, [Одобрение: active, роль, предел, used_registrations++])
  #step(2, 35, 28, 16, [Сессия и привязка устройства])
  #seg(30, 12, 36, 12)
  #seg(68, 12, 74, 12)
  #seg(102, 12, 108, 12)
  #seg(122, 20, 122, 32)
  #seg(108, 43, 102, 43)
  #note(96, 36, [нет])
  #seg(108, 54, 68, 54)
  #note(86, 47, [да])
  #seg(36, 43, 30, 43)
]

// Отправка сообщения
#let message-flow() = block(width: 165mm, height: 62mm)[
  #set text(font: "Times New Roman", size: 7pt)
  #step(2, 4, 25, 18, [Ввод текста на клиенте])
  #step(33, 4, 25, 18, [Шифрование и подпись belT])
  #decision(64, 0, 30, 26, [fn_can_send: роль, права, версия ключа?])
  #step(100, 4, 25, 18, [sp_send_message: INSERT messages])
  #step(131, 4, 30, 18, [Квитанции, unread_count, уведомления])
  #step(100, 34, 61, 16, [Событие WebSocket подписчикам чата])
  #step(33, 34, 61, 16, [Отказ: машиночитаемый код ошибки])
  #seg(27, 13, 33, 13)
  #seg(58, 13, 64, 13)
  #seg(94, 13, 100, 13)
  #seg(125, 13, 131, 13)
  #seg(146, 22, 146, 34)
  #seg(79, 26, 79, 34)
  #note(70, 28, [нет])
]

// Блокировка учётной записи
#let block-flow() = block(width: 165mm, height: 62mm)[
  #set text(font: "Times New Roman", size: 7pt)
  #step(2, 4, 26, 18, [Команда администратора])
  #decision(34, 0, 32, 26, [Второй администратор подтвердил?])
  #step(72, 4, 26, 18, [sp_set_user_state: UPDATE users])
  #step(104, 4, 26, 18, [Завершение активных сессий])
  #step(136, 4, 26, 18, [Отзыв активного устройства])
  #step(104, 34, 58, 16, [Журнал действий + уведомление пользователю])
  #step(34, 34, 64, 16, [Отказ: insufficient_privilege])
  #seg(28, 13, 34, 13)
  #seg(66, 13, 72, 13)
  #seg(98, 13, 104, 13)
  #seg(130, 13, 136, 13)
  #seg(149, 22, 149, 34)
  #seg(50, 26, 50, 34)
  #note(42, 28, [нет])
]
