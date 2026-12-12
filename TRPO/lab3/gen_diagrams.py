#!/usr/bin/env python3
"""Генерация UML- и IDEF-диаграмм лабораторной работы № 3 (ЗПОК).

UML-диаграммы строятся PlantUML, IDEF -- Graphviz (dot).
Запуск: nix-shell -p plantuml graphviz --run 'python3 gen_diagrams.py'
"""
import pathlib
import shutil
import subprocess

HERE = pathlib.Path(__file__).parent
OUT = HERE / "diagrams"

PUML = {}

PUML["uml-usecase"] = """@startuml
left to right direction
skinparam monochrome true
actor "Сотрудник" as E1
actor "Администратор" as E2
actor "Держатель аварийного доступа" as E3
rectangle "Защищённая платформа оперативных коммуникаций" {
  usecase "Зарегистрироваться" as UC1
  usecase "Войти в систему" as UC2
  usecase "Отправить сообщение" as UC3
  usecase "Управлять чатами" as UC4
  usecase "Администрировать" as UC5
  usecase "Вести журнал действий" as UC6
  usecase "Выполнить аварийный доступ" as UC7
}
E1 --> UC1
E1 --> UC2
E1 --> UC3
E1 --> UC4
E2 --> UC5
E3 --> UC7
UC3 ..> UC2 : include
UC5 ..> UC6 : include
UC7 ..> UC6 : include
UC5 ..> UC4 : extend
@enduml
"""

PUML["uml-class"] = """@startuml
skinparam monochrome true
class User {
  +id: uuid
  +login: text
  +roleId: smallint
  +state: user_state
  +individualLimit: integer
  --
  +canSend(chat): boolean
}
class Device {
  +id: uuid
  +userId: uuid
  +state: device_state
  +keyFingerprint: bytea
}
class Session {
  +id: uuid
  +userId: uuid
  +deviceId: uuid
  +tokenHash: bytea
}
class Chat {
  +id: uuid
  +type: chat_type
  +currentKeyVersion: integer
}
class Message {
  +id: uuid
  +chatId: uuid
  +ciphertext: bytea
  +signature: bytea
}
User "1" -- "0..*" Device
User "1" -- "0..*" Session
Device "1" -- "0..*" Session
User "1" -- "0..*" Chat
Chat "1" -- "0..*" Message
User "1" -- "0..*" Message : author
@enduml
"""

PUML["uml-sequence"] = """@startuml
skinparam monochrome true
actor Employee
participant "Клиент (Wails)" as Client
participant "REST API" as API
database "PostgreSQL" as DB
participant "WebSocket" as WS
Employee -> Client : текст сообщения
Client -> Client : шифрование и подпись
Client -> API : POST /messages (шифртекст)
activate API
API -> DB : проверка прав и версии ключа
DB --> API : результат проверки
alt права есть
  API -> DB : INSERT messages, receipts
  DB --> API : id сообщения
  API -> WS : событие new_message
  WS --> Client : событие WebSocket
  API --> Client : 201 Created
else прав нет
  API --> Client : 403 Forbidden
end
deactivate API
Client --> Employee : статус отправки
@enduml
"""

PUML["uml-activity"] = """@startuml
skinparam monochrome true
start
:Ввод текста сообщения;
:Шифрование и подпись на клиенте;
if (Права отправки есть?) then (да)
  :Сохранение шифртекста в БД;
  :Доставка получателям;
  if (Сервер доступен?) then (да)
    :Отметка «отправлено»;
  else (нет)
    :Помещение в очередь outbox;
  endif
else (нет)
  :Вывод сообщения об ошибке;
endif
stop
@enduml
"""

PUML["uml-component"] = """@startuml
skinparam monochrome true
component "Клиентский интерфейс Wails" as UI
component "Модуль шифрования belT СТБ" as Crypto
component "REST API" as API
component "WebSocket-сервер" as WS
component "Процедуры БД" as Proc
database "PostgreSQL 16" as PG
database "SQLite + SQLCipher" as Lite
component "Очередь outbox" as Out
UI --> Crypto : открытый текст
Crypto --> API : шифртекст
API --> Proc
Proc --> PG
API --> WS
WS --> UI
UI --> Lite
UI --> Out
Out --> API : повтор отправки
@enduml
"""

PUML["uml-deployment"] = """@startuml
skinparam monochrome true
node "Рабочее место сотрудника" {
  artifact "ЗПОК-клиент.exe"
  database "SQLite (SQLCipher, FTS5)"
}
node "Сервер предприятия" {
  node "Docker host" {
    artifact "API-контейнер"
    database "PostgreSQL 16"
  }
  artifact "Файловое хранилище"
}
"ЗПОК-клиент.exe" --> "SQLite (SQLCipher, FTS5)"
"ЗПОК-клиент.exe" ..> "API-контейнер" : HTTPS / WSS
"API-контейнер" --> "PostgreSQL 16"
"API-контейнер" --> "Файловое хранилище"
@enduml
"""

PUML["uml-state"] = """@startuml
skinparam monochrome true
[*] --> Sending : создание
Sending --> Sent : сервер подтвердил
Sending --> Failed : ошибка отправки
Sent --> Delivered : доставка получателю
Delivered --> Read : прочтение
Failed --> Sending : повтор из outbox
Read --> [*]
note right of Sending
  state = 'sending'
end note
@enduml
"""

PUML["uml-package"] = """@startuml
skinparam monochrome true
package "Клиент" {
  class "ClientApp"
  class "CryptoService"
}
package "Предметная область" {
  class "User"
  class "Chat"
  class "Message"
}
package "Сервер" {
  class "ApiHandler"
  class "NotificationService"
}
package "Данные" {
  class "PostgresRepo"
  class "SqliteRepo"
}
"Клиент" ..> "Предметная область"
"Клиент" ..> "Данные"
"Сервер" ..> "Предметная область"
"Сервер" ..> "Данные"
@enduml
"""

PUML["uml-object"] = """@startuml
skinparam monochrome true
object "user : User" as u {
  id = 7f3a...
  login = podderegin
  state = active
}
object "device : Device" as d {
  id = 1c02...
  state = active
}
object "chat : Chat" as c {
  id = 9b11...
  type = group
}
object "message : Message" as m {
  id = 4de8...
  state = delivered
}
u -- d
u -- c
c -- m
u -- m : author
@enduml
"""

PUML["uml-communication"] = """@startuml
skinparam monochrome true
object "Сотрудник" as emp
object "Клиент" as cli
object "API" as api
object "БД" as db
object "WebSocket" as ws
emp - cli
cli - api
api - db
api - ws
emp ..> cli : 1: ввести текст
cli ..> api : 2: POST /messages
api ..> db : 3: проверить права
db ..> api : 4: результат
api ..> db : 5: INSERT message
api ..> ws : 6: событие
ws ..> cli : 7: доставка
@enduml
"""

PUML["uml-composite"] = """@startuml
skinparam monochrome true
class Chat {
  +id: uuid
  +type: chat_type
  --
  +currentKeyVersion(): integer
}
class ChatMembers
class ChatKey
class MessageList
Chat *-- ChatMembers : участники
Chat *-- ChatKey : версия ключа
Chat *-- MessageList : история
interface "PortSend" as ps
interface "PortKey" as pk
Chat -- ps
Chat -- pk
@enduml
"""

PUML["uml-interaction"] = """@startuml
skinparam monochrome true
start
group Вход
  :Проверка логина и пароля;
  :Подтверждение ключа личности;
end
group Управление чатами
  if (Роль позволяет?) then (да)
    :Создать чат;
  else (нет)
    :Отказать;
  endif
end
group Обмен сообщениями
  :Зашифровать и отправить;
  :Доставить уведомление;
end
stop
@enduml
"""


DOT = {}
DOT["uml-timing"] = """digraph Timing {
  rankdir=LR; bgcolor=white; nodesep=0.2; ranksep=0.8;
  node [shape=plaintext, fontname="DejaVu Sans", fontsize=10];
  edge [fontname="DejaVu Sans", fontsize=9, arrowhead=vee, color="#333333"];
  label="Timing Diagram: состояние сессии во времени"; labelloc=t; fontsize=14;
  { rank=same; t0 [label="0"]; t5 [label="5"]; t8 [label="8"]; t12 [label="12"]; t15 [label="15"]; }
  t0 -> t5 -> t8 -> t12 -> t15 [style=dotted, arrowhead=none];
  { rank=same; a1 [label="active", shape=box, style=filled, fillcolor="#D5F5E3"];
    a2 [label="idle", shape=box, style=filled, fillcolor="#FCF3CF"];
    a3 [label="active", shape=box, style=filled, fillcolor="#D5F5E3"];
    a4 [label="ended", shape=box, style=filled, fillcolor="#FADBD8"]; }
  a1 -> a2 -> a3 -> a4 [style=invis];
  t0 -> a1 [style=invis]; t5 -> a2 [style=invis]; t8 -> a3 [style=invis]; t12 -> a4 [style=invis];
}
"""


DOT["idef0"] = """digraph IDEF0 {
  rankdir=LR; bgcolor=white; splines=ortho; nodesep=0.6; ranksep=1.2;
  node [shape=box, style=filled, fillcolor="#EAF2F8", fontname="DejaVu Sans", fontsize=11];
  edge [fontname="DejaVu Sans", fontsize=9, color="#333333"];
  label="IDEF0: функциональная модель серверной части ЗПОК\\nI - вход, O - выход, C - управление, M - механизм";
  labelloc=t; fontsize=14;
  A0 [label="A0\\nОбработка\\nзапросов ЗПОК"];
  A1 [label="A1\\nАутентификация\\nи авторизация"];
  A2 [label="A2\\nОбмен\\nсообщениями"];
  A3 [label="A3\\nУправление\\nчатами"];
  A4 [label="A4\\nЖурналирование"];
  E1 [label="Запросы\\nклиента", shape=plaintext, fillcolor=white];
  E2 [label="Политика\\nбезопасности", shape=plaintext, fillcolor=white];
  E3 [label="PostgreSQL,\\nWebSocket", shape=plaintext, fillcolor=white];
  E4 [label="Ответы,\\nуведомления", shape=plaintext, fillcolor=white];
  E1 -> A0 [label="I: запрос"];
  E2 -> A0 [label="C: политика", style=dashed];
  A0 -> E4 [label="O: ответ"];
  A0 -> A1 [label="I"];
  A0 -> A2 [label="I"];
  A0 -> A3 [label="I"];
  A1 -> A4 [label="C: событие", style=dashed];
  A2 -> A4 [label="C: событие", style=dashed];
  A3 -> A4 [label="C: событие", style=dashed];
  A4 -> E3 [label="M: журнал", style=dotted];
}
"""

DOT["idef1"] = """digraph IDEF1 {
  rankdir=LR; bgcolor=white; nodesep=0.5; ranksep=1.0;
  node [shape=record, fontname="DejaVu Sans", fontsize=10];
  edge [fontname="DejaVu Sans", fontsize=8, color="#333333"];
  label="IDEF1: информационная модель (сущности, атрибуты, ключи)"; labelloc=t; fontsize=14;
  users [label="{users|id (PK)\\nlogin\\nrole_id (FK)\\nstate}"];
  roles [label="{roles|id (PK)\\ncode (AK)\\nrank}"];
  devices [label="{devices|id (PK)\\nuser_id (FK)\\nstate}"];
  sessions [label="{sessions|id (PK)\\nuser_id (FK)\\ndevice_id (FK)}"];
  chats [label="{chats|id (PK)\\ntype\\ncreated_by (FK)}"];
  members [label="{chat_members|chat_id (PK,FK)\\nuser_id (PK,FK)\\nis_owner}"];
  messages [label="{messages|id (PK)\\nchat_id (FK)\\nauthor_id (FK)}"];
  roles -> users [label="1:N"];
  users -> devices [label="1:N"];
  users -> sessions [label="1:N"];
  devices -> sessions [label="1:N"];
  users -> members [label="1:N"];
  chats -> members [label="1:N"];
  chats -> messages [label="1:N"];
  users -> messages [label="1:N"];
}
"""

DOT["idef3"] = """digraph IDEF3 {
  rankdir=LR; bgcolor=white; nodesep=0.6; ranksep=1.0;
  node [shape=box, style=filled, fillcolor="#FEF9E7", fontname="DejaVu Sans", fontsize=10];
  edge [fontname="DejaVu Sans", fontsize=8];
  label="IDEF3: последовательность процессов (UOB) и логические связки"; labelloc=t; fontsize=14;
  U1 [label="UOB 1\\nПриём запроса"];
  U2 [label="UOB 2\\nПроверка прав"];
  U3 [label="UOB 3\\nСохранение сообщения"];
  U4 [label="UOB 4\\nДоставка уведомления"];
  J1 [label="J1 &", shape=diamond, fillcolor="#FADBD8"];
  U1 -> J1;
  J1 -> U2 [label="ветка 1"];
  J1 -> U3 [label="ветка 2"];
  U2 -> U4 [label="关联的 previous"];
  U3 -> U4;
}
"""

DOT["idef4"] = """digraph IDEF4 {
  rankdir=TB; bgcolor=white; nodesep=0.5; ranksep=0.9;
  node [shape=record, fontname="DejaVu Sans", fontsize=10];
  edge [fontname="DejaVu Sans", fontsize=8];
  label="IDEF4: объектная модель (классы, наследование, агрегация)"; labelloc=t; fontsize=14;
  Entity [label="{Entity|+id: uuid}"];
  User [label="{User|+login\\n+state}"];
  Device [label="{Device|+fingerprint}"];
  Chat [label="{Chat|+type}"];
  Message [label="{Message|+ciphertext\\n+send()}"];
  Entity -> User [arrowhead=none, label="супертип"];
  User -> Device [arrowhead=diamond, label="агрегация"];
  Chat -> Message [arrowhead=diamond, label="агрегация"];
  User -> Chat [label="participates"];
}
"""

DOT["idef5"] = """digraph IDEF5 {
  rankdir=TB; bgcolor=white; nodesep=0.5; ranksep=0.9;
  node [shape=ellipse, style=filled, fillcolor="#E8F8F5", fontname="DejaVu Sans", fontsize=10];
  edge [fontname="DejaVu Sans", fontsize=8];
  label="IDEF5: онтология предметной области"; labelloc=t; fontsize=14;
  Object [label="Объект"];
  Subject [label="Субъект"];
  User [label="Пользователь"];
  Employee [label="Сотрудник"];
  Admin [label="Администратор"];
  Chat [label="Чат"];
  Direct [label="Личный чат"];
  Group [label="Групповой чат"];
  Message [label="Сообщение"];
  Object -> Subject [label="participates_in"];
  Subject -> User [label="is_a"];
  User -> Employee [label="is_a"];
  User -> Admin [label="is_a"];
  Chat -> Direct [label="is_a"];
  Chat -> Group [label="is_a"];
  User -> Message [label="authors"];
  Chat -> Message [label="contains"];
}
"""


def main():
    OUT.mkdir(exist_ok=True)
    plantuml = shutil.which("plantuml") or "plantuml"
    for name, src in PUML.items():
        f = OUT / f"{name}.puml"
        f.write_text(src, encoding="utf-8")
        subprocess.run([plantuml, "-tsvg", str(f)], check=True)
        subprocess.run([plantuml, "-tpng", str(f)], check=True)
        print("ok", name)
    # IDEF1X берём из lab2new — она уже построена из актуального DDL.
    src = HERE.parent / "lab2new" / "diagrams" / "server-idef1x-grouped.png"
    if src.exists():
        shutil.copy(src, OUT / "idef1x.png")
        print("ok idef1x (copy)")
    for name, src in DOT.items():
        f = OUT / f"{name}.dot"
        f.write_text(src, encoding="utf-8")
        subprocess.run(["dot", "-Tsvg", str(f), "-o", str(OUT / f"{name}.svg")], check=True)
        subprocess.run(["dot", "-Tpng", str(f), "-o", str(OUT / f"{name}.png")], check=True)
        print("ok", name)


if __name__ == "__main__":
    main()
