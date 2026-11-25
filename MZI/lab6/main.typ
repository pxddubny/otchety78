#import "lib/stp2024.typ"
#show: stp2024.template

#include "Title.typ"

#counter(page).update(2)

#stp2024.full_outline()

= Постановка задачи

Целью лабораторной работы является изучение электронной цифровой подписи и практическая реализация программного средства формирования и проверки ЭЦП на базе алгоритма ГОСТ Р 34.10-2012 на языке программирования Go.

В рамках работы требуется:
- изучить теоретические основы электронной цифровой подписи и алгоритма ГОСТ Р 34.10-2012;
- реализовать арифметику эллиптических кривых над конечным полем;
- реализовать генерацию открытого и закрытого ключей для кривых 256 и 512 бит;
- реализовать формирование и проверку электронной цифровой подписи;
- реализовать хранение ключей и интерфейс командной строки;
- протестировать реализацию на контрольных примерах и сценариях подделки сообщения и подписи.

= Краткие теоретические сведения

== Общие сведения об электронной цифровой подписи

Электронной цифровой подписью называется криптографическое преобразование сообщения, которое позволяет проверить его авторство и целостность. В отличие от симметричного шифрования, ЭЦП использует два ключа: закрытый ключ применяется для формирования подписи и известен только владельцу, а открытый ключ применяется для проверки подписи и может быть опубликован.

Электронная цифровая подпись должна обеспечивать аутентификацию автора, контроль целостности документа и невозможность отказа от авторства. Стойкость подписи основывается на сложности решения некоторой математической задачи, вычислительно неразрешимой без знания закрытого ключа. В алгоритме ГОСТ Р 34.10-2012 такой задачей является задача дискретного логарифмирования в группе точек эллиптической кривой: по известной точке Q = dP вычислительно сложно найти скаляр d.

== Параметры алгоритма

Алгоритм ГОСТ Р 34.10-2012 задаёт эллиптическую кривую над простым конечным полем. Кривая описывается уравнением

$ y^2 = x^3 + a x + b mod p $

где p -- большое простое число, а коэффициенты a и b удовлетворяют условию невырожденности (неособости)

$ 4 a^3 + 27 b^2 mod p != 0 $

Это условие гарантирует, что кривая не имеет особых точек (каспов и самопересечений), а значит, на её точках корректно определена групповая операция сложения.

Для каждой кривой задаются простое число p, коэффициенты a и b, простое число q -- порядок подгруппы точек, порождённой точкой P, и сама порождающая точка P = (x_P, y_P). Полный порядок кривой равен n = h q, где h -- кофактор. В обеих используемых кривых h = 1, поэтому в программной реализации поле для кофактора отсутствует.

В работе используются две кривые: 256-битная кривая с тестовыми параметрами из RFC 7091 и 512-битная кривая с параметрами TC26 из RFC 9215. Дополнительно для кривой определены её размер в байтах и имя, которое используется при хранении ключей.

Групповая операция на точках кривой реализуется через операции сложения двух различных точек и удвоения точки. Скалярное умножение kP выполняется методом double-and-add и требует порядка O(log k) операций над точками, что делает его пригодным для практического применения при 256- и 512-битных скалярах.

== Хеш-функция

В качестве хеш-функции в ГОСТ Р 34.10-2012 применяется ГОСТ Р 34.11-2012 («Стрибог»). Размер хеш-значения должен соответствовать размеру кривой: для 256-битной кривой используется Стрибог-256 (32 байта), для 512-битной -- Стрибог-512 (64 байта). Это обеспечивает согласованность приведения хеш-значения по модулю q с порядком подгруппы и определяет размер подписи.

Хеш-функция не входит в сам стандарт подписи, но является его обязательным внешним компонентом: без фиксированной хеш-функции невозможно однозначно восстановить e из сообщения M.

== Формирование подписи

Для формирования подписи по сообщению M вычисляется хеш-значение h(M) и приводится по модулю q:

$ e = h(M) mod q $

Если полученное значение равно нулю, оно заменяется единицей. Затем выбирается случайное число k из диапазона от 1 до q - 1, вычисляется точка C = kP и её координата x(C). Первая компонента подписи определяется как

$ r = x(C) mod q $

Вторая компонента вычисляется по формуле

$ s = (r d + k e) mod q $

где d -- закрытый ключ. Если r или s равны нулю, выбирается новое значение k и вычисления повторяются.

Значение k должно быть случайным и одноразовым: повторное использование k для двух разных сообщений позволяет вычислить закрытый ключ d из системы двух уравнений s_1 = (r d + k e_1) mod q и s_2 = (r d + k e_2) mod q простым вычитанием. Поэтому k генерируется криптографически стойким генератором случайных чисел.

Подпись состоит из двух чисел r и s и хранится в виде последовательности S || R, где каждое число занимает столько байт, сколько занимает порядок q: 32 байта для 256-битной кривой и 64 байта для 512-битной. Итоговый размер подписи составляет 64 и 128 байт соответственно.

== Проверка подписи

Проверяющий получает сообщение M, подпись (r, s) и открытый ключ Q. Сначала проверяется, что числа r и s лежат в диапазоне от 1 до q - 1. Затем вычисляется хеш-значение e и обратное значение

$ v = e^(-1) mod q $

По нему определяются коэффициенты

$ z_1 = s v mod q $

$ z_2 = -r v mod q $

Вычисляется точка

$ C = z_1 P + z_2 Q $

и проверяется равенство

$ x(C) mod q = r $

Если равенство выполняется, подпись считается действительной. При изменении сообщения, подписи или открытого ключа равенство нарушается.

Корректность проверки следует из того, что проверяющий восстанавливает ту же точку C, которую подписывающий получил на этапе формирования подписи. Действительно, подставляя Q = dP, получаем

$ C = z_1 P + z_2 Q = z_1 P + z_2 d P = (z_1 + z_2 d) P $

Подставляя выражения для z_1, z_2 и v, находим

$ z_1 + z_2 d = s v - r v d = v (s - r d) $

Поскольку по построению s - r d = k e mod q, а v = e^(-1) mod q, имеем

$ v (s - r d) = e^(-1) k e = k $

Следовательно, C = kP. То есть проверяющий собирает ту же точку C, что и подписывающий, не зная при этом ни k, ни d. Совпадение x(C) mod q с r означает, что подпись сформирована владельцем закрытого ключа d.

== Хранение ключей

Открытый ключ содержит имя кривой и координаты точки Q, закрытый ключ дополнительно содержит скаляр d. Файлы ключей представляют собой текстовые файлы, в каждой строке которых записана пара «имя поля = значение» в шестнадцатеричном виде. При загрузке закрытого ключа проверяется диапазон скаляра d, принадлежность точки Q кривой и выполнение равенства Q = dP. Закрытый ключ сохраняется с правами доступа 600, открытый -- с правами 644.

= Ход работы

== Структура программного средства

Реализация выполнена на языке программирования Go. Программа организована в виде набора пакетов. Пакет gost3410 содержит параметры кривых, арифметику эллиптических кривых, генерацию ключей, формирование и проверку подписи, а также чтение и запись ключевых файлов. Пакет sign определяет интерфейсы подписывающего и проверяющего устройства. Пакеты config и app обеспечивают разбор аргументов командной строки и выполнение выбранной операции.

Для подписи и проверки используются интерфейсы Signer и Verifier. Интерфейс Signer содержит методы Sign и Digest, интерфейс Verifier -- методы Verify и Digest. Благодаря этому приложение не зависит от конкретной реализации алгоритма и может работать с любым объектом, удовлетворяющим этим интерфейсам.

== Интерфейс командной строки

Семейство алгоритмов задаётся флагом family со значением sign. Режим работы выбирается флагом mode: sign для формирования подписи и verify для проверки. Алгоритм задаётся флагом algorithm и принимает значения gost3410-256 или gost3410-512. Путь к входному файлу задаётся флагом in, путь к файлу подписи -- флагом out при подписи и флагом sig при проверке.

При подписи можно использовать готовый закрытый ключ с помощью флага privKey или сгенерировать новую пару с помощью флага genKey. При проверке требуется открытый ключ pubKey и файл подписи sig. Неправильное сочетание флагов, отсутствие обязательных аргументов и несоответствие ключа режиму приводят к сообщению об ошибке и ненулевому коду возврата.

При подписи программа выводит дайджест сообщения, компоненты r и s, а также записывает подпись в файл, если указан флаг out. При проверке выводится дайджест и строка valid при успешной проверке. Если подпись неверна, выводится сообщение signature is invalid, а программа завершается с ошибкой.

#pagebreak()
#stp2024.heading_unnumbered[Заключение]

В ходе выполнения лабораторной работы были изучены принципы построения электронной цифровой подписи и алгоритм ГОСТ Р 34.10-2012. На языке программирования Go была реализована арифметика эллиптических кривых, генерация ключевых пар, формирование и проверка подписи для кривых 256 и 512 бит, а также хранение ключей и интерфейс командной строки.

Проведённое тестирование подтвердило корректность реализации. Формирование подписи совпадает с контрольным примером RFC 7091 и результатами независимой реализации pygost для обеих кривых. Подпись успешно проверяется для исходного сообщения и отвергается при изменении сообщения, подписи или открытого ключа. Повреждённые и неполные файлы ключей корректно отбрасываются.

Таким образом, поставленные цели и задачи были достигнуты. Реализация алгоритма ГОСТ Р 34.10-2012 позволила получить практический опыт работы с электронной цифровой подписью и понять связь между криптографической стойкостью и сложностью задачи дискретного логарифмирования на эллиптической кривой.
#stp2024.appendix(type:[обязательное], title:[Листинг программного кода])[

#set par(justify: false)
#show raw.where(block: true): it => {
  for line in it.text.split("\n") {
    if line == "" { linebreak() } else { text(size: 9pt, raw(line, block: false)); linebreak() }
  }
}

  #stp2024.listing[Параметры кривых, арифметика и операции подписи][
```
package gost3410

import (
	"crypto/rand"
	"errors"
	"fmt"
	"math/big"

	"github.com/pxddubny/CipherHub/internal/cryptolab/hash"
)

type Curve struct {
	Name string
	Bits int
	P    *big.Int
	A    *big.Int
	B    *big.Int
	Q    *big.Int
	Gx   *big.Int
	Gy   *big.Int
}

func mustBig(hex string) *big.Int {
	value, ok := new(big.Int).SetString(hex, 16)
	if !ok {
		panic("gost3410: invalid curve constant " + hex)
	}
	return value
}

var Curve256 = &Curve{
	Name: "gost3410-256",
	Bits: 256,
	P:    mustBig("80000000000000000000000000000000000000000000​00000000000000000431"),
	A:    big.NewInt(7),
	B:    mustBig("5FBFF498AA938CE739B8E022FBAFEF40563F6E6A3472​FC2A514C0CE9DAE23B7E"),
	Q:    mustBig("8000000000000000000000000000000150FE8A189297​6154C59CFC193ACCF5B3"),
	Gx:   big.NewInt(2),
	Gy:   mustBig("08E2A8A0E65147D4BD6316030E16D19C85C97F0A9CA2​67122B96ABBCEA7E8FC8"),
}

var Curve512 = &Curve{
	Name: "gost3410-512",
	Bits: 512,
	P:    mustBig("4531ACD1FE0023C7550D267B6B2FEE80922B14B2FFB9​0F04D4EB7C09B5D2D15DF1D852741AF4704A0458047E80E4546D35B8336F​AC224DD81664BBF528BE6373"),
	A:    big.NewInt(7),
	B:    mustBig("1CFF0806A31116DA29D8CFA54E57EB748BC5F377E494​00FDD788B649ECA1AC4361834013B2AD7322480A89CA58E0CF74BC9E540C​2ADD6897FAD0A3084F302ADC"),
	Q:    mustBig("4531ACD1FE0023C7550D267B6B2FEE80922B14B2FFB9​0F04D4EB7C09B5D2D15DA82F2D7ECB1DBAC719905C5EECC423F1D86E25ED​BE23C595D644AAF187E6E6DF"),
	Gx:   mustBig("24D19CC64572EE30F396BF6EBBFD7A6C5213B3B3D705​7CC825F91093A68CD762FD60611262CD838DC6B60AA7EEE804E28BC84997​7FAC33B4B530F1B120248A9A"),
	Gy:   mustBig("2BB312A43BD2CE6E0D020613C857ACDDCFBF061E91E5​F2C3F32447C259F39B2C83AB156D77F1496BF7EB3351E1EE4E43DC1A18B9​1B24640B6DBB92CB1ADD371E"),
}

func CurveByAlgorithm(algorithm string) (*Curve, error) {
	switch algorithm {
	case Curve256.Name:
		return Curve256, nil
	case Curve512.Name:
		return Curve512, nil
	default:
		return nil, fmt.Errorf("gost3410: unknown algorithm %q", algorithm)
	}
}

func IsAlgorithm(algorithm string) bool {
	return algorithm == Curve256.Name || algorithm == Curve512.Name
}

func (c *Curve) Size() int {
	return c.Bits / 8
}

type point struct {
	x   *big.Int
	y   *big.Int
	inf bool
}

var pointAtInfinity = &point{inf: true}

func (c *Curve) add(p, q *point) *point {
	switch {
	case p.inf:
		return q
	case q.inf:
		return p
	case p.x.Cmp(q.x) == 0 && p.y.Cmp(q.y) == 0:
		return c.double(p)
	case p.x.Cmp(q.x) == 0:
		return &point{inf: true}
	}

	lambda := new(big.Int).Sub(q.y, p.y)
	den := new(big.Int).Sub(q.x, p.x)
	lambda.Mul(lambda, new(big.Int).ModInverse(den, c.P))
	lambda.Mod(lambda, c.P)

	x := new(big.Int).Mul(lambda, lambda)
	x.Sub(x, p.x)
	x.Sub(x, q.x)
	x.Mod(x, c.P)

	y := new(big.Int).Sub(p.x, x)
	y.Mul(y, lambda)
	y.Sub(y, p.y)
	y.Mod(y, c.P)

	return &point{x: x, y: y}
}

func (c *Curve) double(p *point) *point {
	if p.inf || p.y.Sign() == 0 {
		return &point{inf: true}
	}

	lambda := new(big.Int).Mul(p.x, p.x)
	lambda.Mul(lambda, big.NewInt(3))
	lambda.Add(lambda, c.A)
	lambda.Mul(lambda, new(big.Int).ModInverse(new(big.Int).Lsh(p.y, 1), c.P))
	lambda.Mod(lambda, c.P)

	x := new(big.Int).Mul(lambda, lambda)
	x.Sub(x, new(big.Int).Lsh(p.x, 1))
	x.Mod(x, c.P)

	y := new(big.Int).Sub(p.x, x)
	y.Mul(y, lambda)
	y.Sub(y, p.y)
	y.Mod(y, c.P)

	return &point{x: x, y: y}
}

func (c *Curve) scalarMult(k *big.Int, p *point) *point {
	result := pointAtInfinity
	addend := p
	for i := 0; i < k.BitLen(); i++ {
		if k.Bit(i) == 1 {
			result = c.add(result, addend)
		}
		addend = c.double(addend)
	}
	return result
}

func (c *Curve) isOnCurve(p *point) bool {
	if p == nil || p.inf || p.x == nil || p.y == nil {
		return false
	}
	if p.x.Sign() < 0 || p.x.Cmp(c.P) >= 0 || p.y.Sign() < 0 ||​ p.y.Cmp(c.P) >= 0 {
		return false
	}

	left := new(big.Int).Mul(p.y, p.y)
	left.Mod(left, c.P)

	right := new(big.Int).Mul(p.x, p.x)
	right.Mul(right, p.x)
	right.Add(right, new(big.Int).Mul(c.A, p.x))
	right.Add(right, c.B)
	right.Mod(right, c.P)

	return left.Cmp(right) == 0
}

func (c *Curve) generator() *point {
	return &point{x: c.Gx, y: c.Gy}
}

type PublicKey struct {
	Curve *Curve
	X     *big.Int
	Y     *big.Int
}

func (k *PublicKey) Valid() bool {
	if k == nil || k.Curve == nil || k.X == nil || k.Y == nil {
		return false
	}
	return k.Curve.isOnCurve(&point{x: k.X, y: k.Y})
}

type PrivateKey struct {
	Curve  *Curve
	D      *big.Int
	Public PublicKey
}

func generateScalar(c *Curve) (*big.Int, error) {
	limit := new(big.Int).Sub(c.Q, big.NewInt(1))
	k, err := rand.Int(rand.Reader, limit)
	if err != nil {
		return nil, err
	}
	return k.Add(k, big.NewInt(1)), nil
}

func GenerateKey(algorithm string) (*PrivateKey, error) {
	c, err := CurveByAlgorithm(algorithm)
	if err != nil {
		return nil, err
	}

	d, err := generateScalar(c)
	if err != nil {
		return nil, fmt.Errorf("gost3410: cannot generate private key: %w", err)
	}

	public := c.scalarMult(d, c.generator())

	return &PrivateKey{
		Curve:  c,
		D:      d,
		Public: PublicKey{Curve: c, X: public.x, Y: public.y},
	}, nil
}

func digestToScalar(digest []byte, c *Curve) *big.Int {
	e := new(big.Int).SetBytes(digest)
	e.Mod(e, c.Q)
	if e.Sign() == 0 {
		e.SetInt64(1)
	}
	return e
}

func SignatureSize(c *Curve) int {
	return 2 * c.Size()
}

func marshalSignature(c *Curve, r, s *big.Int) []byte {
	size := c.Size()
	out := make([]byte, 2*size)
	s.FillBytes(out[:size])
	r.FillBytes(out[size:])
	return out
}

func unmarshalSignature(c *Curve, signature []byte) (r, s *b​ig.Int, err error) {
	size := c.Size()
	if len(signature) != 2*size {
		return nil, nil, fmt.Errorf("gost3410: invalid signature l​ength: got %d bytes, want %d", len(signature), 2*size)
	}
	s = new(big.Int).SetBytes(signature[:size])
	r = new(big.Int).SetBytes(signature[size:])
	return r, s, nil
}

func Sign(c *Curve, d *big.Int, digest []byte, k *big.Int) (​[]byte, error) {
	if c == nil || d == nil {
		return nil, errors.New("gost3410: curve and private key are required")
	}
	if d.Sign() <= 0 || d.Cmp(c.Q) >= 0 {
		return nil, errors.New("gost3410: private key is out of range")
	}

	e := digestToScalar(digest, c)
	fixed := k != nil

	for {
		if k == nil {
			var err error
			k, err = generateScalar(c)
			if err != nil {
				return nil, fmt.Errorf("gost3410: cannot generate nonce: %w", err)
			}
		}
		if k.Sign() <= 0 || k.Cmp(c.Q) >= 0 {
			return nil, errors.New("gost3410: nonce is out of range")
		}

		pt := c.scalarMult(k, c.generator())
		r := new(big.Int).Mod(pt.x, c.Q)
		if r.Sign() == 0 {
			if fixed {
				return nil, errors.New("gost3410: nonce produces r = 0")
			}
			k = nil
			continue
		}

		s := new(big.Int).Mul(r, d)
		s.Add(s, new(big.Int).Mul(k, e))
		s.Mod(s, c.Q)
		if s.Sign() == 0 {
			if fixed {
				return nil, errors.New("gost3410: nonce produces s = 0")
			}
			k = nil
			continue
		}

		return marshalSignature(c, r, s), nil
	}
}

func Verify(c *Curve, pub *PublicKey, digest, signature []byte) bool {
	if c == nil || pub == nil || pub.Curve != c || !pub.Valid() {
		return false
	}

	r, s, err := unmarshalSignature(c, signature)
	if err != nil {
		return false
	}
	if r.Sign() <= 0 || r.Cmp(c.Q) >= 0 || s.Sign() <= 0 || s.Cmp(c.Q) >= 0 {
		return false
	}

	e := digestToScalar(digest, c)
	v := new(big.Int).ModInverse(e, c.Q)
	if v == nil {
		return false
	}

	z1 := new(big.Int).Mul(s, v)
	z1.Mod(z1, c.Q)

	z2 := new(big.Int).Mul(r, v)
	z2.Neg(z2)
	z2.Mod(z2, c.Q)

	q := &point{x: pub.X, y: pub.Y}
	pt := c.add(c.scalarMult(z1, c.generator()), c.scalarMult(z2, q))
	if pt.inf {
		return false
	}

	z := new(big.Int).Mod(pt.x, c.Q)
	return z.Cmp(r) == 0
}

func (k *PrivateKey) Digest(message []byte) []byte {
	if k.Curve.Bits == 256 {
		digest := hash.Streebog256(message)
		return digest[:]
	}
	digest := hash.Streebog512(message)
	return digest[:]
}

func (k *PrivateKey) Sign(message []byte) ([]byte, error) {
	return Sign(k.Curve, k.D, k.Digest(message), nil)
}

func (k *PublicKey) Digest(message []byte) []byte {
	if k.Curve.Bits == 256 {
		digest := hash.Streebog256(message)
		return digest[:]
	}
	digest := hash.Streebog512(message)
	return digest[:]
}

func (k *PublicKey) Verify(message, signature []byte) bool {
	return Verify(k.Curve, k, k.Digest(message), signature)
}
```
  ]
  #stp2024.listing[Интерфейсы подписывающего и проверяющего][
```
package sign

type Signer interface {
	Sign(message []byte) ([]byte, error)
	Digest(message []byte) []byte
}

type Verifier interface {
	Verify(message, signature []byte) bool
	Digest(message []byte) []byte
}
```
  ]
  

]
