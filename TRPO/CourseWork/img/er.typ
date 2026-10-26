#let seg(x1, y1, x2, y2) = place(
  top + left,
  dx: x1 * 1mm,
  dy: y1 * 1mm,
  line(
    start: (0mm, 0mm),
    end: ((x2 - x1) * 1mm, (y2 - y1) * 1mm),
    stroke: 0.5pt + rgb("#666666"),
  ),
)

#let rel(pts) = {
  for i in range(pts.len() - 1) {
    seg(pts.at(i).at(0), pts.at(i).at(1), pts.at(i + 1).at(0), pts.at(i + 1).at(1))
  }
}

#let ent(x, y, w, h, name, attrs) = place(
  top + left,
  dx: x * 1mm,
  dy: y * 1mm,
  rect(
    width: w * 1mm,
    height: h * 1mm,
    stroke: 0.6pt,
    fill: white,
    inset: 1mm,
  )[
    #set text(size: 6pt, font: "Times New Roman", hyphenate: false)
    #set par(leading: 0.85em, justify: false, first-line-indent: 0pt)
    #text(size: 7pt, weight: "bold")[#name]
    #v(0.2mm)
    #line(length: 100%, stroke: 0.3pt)
    #v(0.4mm)
    #stack(spacing: 0.3mm, ..attrs.map(a => text(a)))
  ],
)

#let er-diagram() = block(width: 165mm, height: 216mm)[
  #set text(font: "Times New Roman", size: 6pt)

  // Связи (рисуются первыми, чтобы линии уходили под блоки)
  #rel(((27, 40), (27, 56)))
  #rel(((27, 88), (27, 100)))
  #rel(((4, 22), (1.5, 22), (1.5, 118), (4, 118)))
  #rel(((4, 10), (2.5, 10), (2.5, 164), (4, 164)))
  #rel(((50, 14), (60, 14)))
  #rel(((50, 26), (56, 26), (56, 70), (60, 70)))
  #rel(((84, 40), (84, 52)))
  #rel(((108, 30), (113, 30), (113, 125), (108, 125)))
  #rel(((108, 142), (116, 142), (116, 24), (118, 24)))
  #rel(((108, 132), (114, 132), (114, 65), (118, 65)))
  #rel(((108, 138), (117, 138), (117, 103), (118, 103)))
  #rel(((50, 34), (53, 34), (53, 200), (111, 200), (111, 72), (118, 72)))
  #rel(((50, 38), (58, 38), (58, 204), (119, 204), (119, 110), (118, 110)))
  #rel(((50, 30), (51, 30), (51, 176), (60, 176)))
  #rel(((60, 36), (54, 36), (54, 190), (60, 190)))
  #rel(((50, 130), (57, 130), (57, 168), (60, 168)))
  #rel(((84, 148), (84, 160)))
  #rel(((50, 18), (57.5, 18), (57.5, 208), (140, 208), (140, 156)))

  // Сущности
  #ent(4, 8, 46, 32, "users", (
    "id PK", "username", "role", "state",
    "can_create_invites", "password_hash",
  ))
  #ent(4, 56, 46, 32, "invites", (
    "id PK", "token_hash", "created_by FK",
    "expires_at", "max_registrations", "used_count",
  ))
  #ent(4, 100, 46, 36, "registration_requests", (
    "id PK", "invite_id FK", "username", "status",
    "submitted_at", "reviewed_by FK", "created_user_id FK",
  ))
  #ent(4, 150, 46, 28, "user_sessions", (
    "id PK", "user_id FK", "refresh_token_hash",
    "expires_at", "revoked_at",
  ))

  #ent(60, 8, 48, 32, "chats", (
    "id PK", "type", "title", "created_by FK",
    "direct_key", "updated_at",
  ))
  #ent(60, 52, 48, 40, "chat_members", (
    "id PK", "chat_id FK", "user_id FK", "role",
    "can_send_messages", "can_react", "unread_count", "left_at",
  ))
  #ent(60, 104, 48, 44, "messages", (
    "id PK", "chat_id FK", "sender_id FK", "message_type",
    "ciphertext", "nonce", "mac", "created_at", "deleted_at",
  ))
  #ent(60, 160, 48, 36, "notifications", (
    "id PK", "user_id FK", "event_type", "chat_id FK",
    "message_id FK", "request_id FK", "read_at",
  ))

  #ent(118, 8, 47, 32, "attachments", (
    "id PK", "message_id FK", "original_filename",
    "mime_type", "size_bytes", "storage_path",
  ))
  #ent(118, 52, 47, 26, "message_receipts", (
    "message_id PK/FK", "user_id PK/FK",
    "delivered_at", "read_at",
  ))
  #ent(118, 90, 47, 26, "message_reactions", (
    "message_id PK/FK", "user_id PK/FK",
    "reaction", "created_at",
  ))
  #ent(118, 128, 47, 28, "journal_events", (
    "id PK", "event_type", "actor_user_id FK",
    "details", "created_at",
  ))

  // Пояснения
  #place(top + left, dx: 4mm, dy: 210mm, text(size: 5.6pt)[
    PK -- первичный ключ; FK -- внешний ключ. Все показанные связи имеют кардинальность 1:N; сторона «1» -- сущность, на которую ссылается внешний ключ.
  ])
]

