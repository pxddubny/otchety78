#import "lib/stp2024.typ"
#show: stp2024.template

#include "Title.typ"

#counter(page).update(2)

#stp2024.full_outline()

= Постановка задачи

Целью лабораторной работы является изучение симметричной блочной криптографии на примере белорусского стандарта шифрования СТБ 34.101.31-2011, а также практическая реализация алгоритма шифрования Belt на языке программирования Go.

В рамках работы требуется:
- изучить теоретические основы стандарта СТБ 34.101.31-2011, включая структуру блочного шифра, систему тактовых ключей и подстановочное преобразование;
- реализовать алгоритм шифрования блока стандарта СТБ 34.101.31-2011;
- реализовать программные средства шифрования и расшифрования текстовых файлов в режимах простой замены (ECB) и гаммирования с обратной связью (CFB);
- протестировать корректность реализации на примере шифрования и расшифрования данных.

= Краткие теоретические сведения

СТБ 34.101.31-2011 является государственным стандартом Республики Беларусь и определяет семейство криптографических алгоритмов, предназначенных для обеспечения конфиденциальности и контроля целостности данных. Базовым элементом стандарта является алгоритм шифрования блока данных Belt.

Обрабатываемыми данными являются двоичные слова (сообщения). Криптографические алгоритмы шифрования и контроля целостности делятся на группы: алгоритмы шифрования в режиме простой замены, в режиме гаммирования, гаммирования с обратной связью, а также алгоритм выработки имитовставки.

Алгоритм Belt является SP-сетью и работает с блоками размером 128 бит (16 байт) на ключе длиной 256 бит (32 байта). Шифрование блока выполняется за 8 раундов, в каждом из которых используются преобразования с тактовыми ключами.

Ключ записывается в виде восьми 32-битных подключей, из которых формируются 56 тактовых ключей: тактовые ключи получаются повторением подключей.

Схема работы алгоритма Belt представлена на рисунке @risunok.
#figure(
  caption : [Блок-схема работы алгоритма шифрования СТБ 34.101.31-2011],
  image(
    width:45%,
    "risunok2.png"
  )
) <risunok>

Вспомогательным преобразованием алгоритма является функция g, которая выполняет подстановку каждого байта с помощью фиксированной таблицы и последующий циклический сдвиг результата влево. В зависимости от величины сдвига (5, 13 или 21 бит) используются функции g5, g13 и g21. Операции сложения и вычитания выполняются по модулю 2^32.

Каждый раунд шифрования состоит из следующих преобразований: к слову прибавляется тактовый ключ, результат проходит через подстановку H, применяется циклический сдвиг, полученное значение складывается или вычитается из соседних слов, после чего выполняется перестановка слов блока. Для расшифрования раунды выполняются в обратном порядке.

== Режим простой замены (ECB)

Режим простой замены является основным режимом работы блочного шифра. В данном режиме открытый текст разбивается на блоки по 16 байт, каждый блок шифруется независимо на одном и том же ключе. Блоки, зашифрованные таким образом, не влияют друг на друга, поэтому режим позволяет выполнять параллельное шифрование.

Для сообщений, длина которых не кратна размеру блока, используется дополнение по стандарту PKCS#7: к сообщению добавляются байты, значение которых равно длине дополнения. При расшифровании дополнение удаляется.

== Режим гаммирования с обратной связью (CFB)

Режим гаммирования с обратной связью является поточным режимом шифрования, позволяющим обрабатывать сообщения произвольной длины. Входными данными являются сообщение X, ключ и синхропосылка S длиной 128 бит.

Входное сообщение записывается в виде X1 ‖ X2 ‖ ... ‖ Xn, где все блоки, кроме последнего, имеют длину 128 бит. При зашифровании используется вспомогательный блок Y0 = S.

Поскольку обратная связь берётся от предыдущего зашифрованного блока, длина выходных данных совпадает с длиной входных.

= Ход работы

Реализация выполнена на языке программирования Go. Программа организована в виде набора пакетов: пакет internal/cryptolab/sym содержит блочный шифр Belt и режимы шифрования, пакет internal/padding реализует дополнение по стандарту PKCS#7, а пакеты internal/config и internal/app обеспечивают разбор аргументов командной строки и выполнение операций шифрования и расшифрования.

Интерфейс блочного шифра описывается интерфейсом BlockCipher, который определяет методы BlockSize, EncryptBlock и DecryptBlock. Все режимы работы (ECB, CFB) реализованы на основе этого интерфейса, что позволяет использовать их с любым поддерживаемым шифром.

Режимы работы описываются интерфейсом Mode с методами Encrypt и Decrypt, принимающими и возвращающими байтовые срезы.

Ключ шифрования представляет собой массив из 32 байт (256 бит). Синхропосылка для режима CFB представляет собой массив из 16 байт (128 бит) и должна совпадать по длине с размером блока шифра, что проверяется при создании режима.

Блочный шифр Belt реализован в структуре Belt. При создании шифра проверяется длина ключа, после чего ключ преобразуется в восемь 32-битных подключей subkeys. Функция roundKeys формирует массив из 56 тактовых ключей путём циклического повторения подключей.

Функция g выполняет подстановку каждого байта 32-битного слова в соответствии с таблицей H и циклический сдвиг результата влево на заданное число бит. В раунде используются функции g5, g13 и g21 с шагами 5, 13 и 21 бит соответственно.

Метод EncryptBlock выполняет восемь раундов шифрования. На каждом раунде выбирается группа из семи тактовых ключей, выполняются преобразования над словами a, b, c, d: к слову прибавляется тактовый ключ, результат проходит через подстановку H и циклический сдвиг, к полученном значению применяется XOR или сложение со смежными словами, после чего слова переставляются. Метод DecryptBlock выполняет те же раунды в обратном порядке, восстанавливая открытый текст.

Режим простой замены реализован в структуре ecb. При шифровании входные данные дополняются до длины, кратной размеру блока, после чего каждый блок независимо шифруется методом EncryptBlock. При расшифровании данные поблочно расшифровываются, после чего удаляется дополнение PKCS#7.

Режим гаммирования с обратной связью реализован в структуре cfb. В процессе шифрования предыдущий зашифрованный блок (либо синхропосылка для первого блока) используется в качестве состояния, которое шифруется методом EncryptBlock. К полученной гамме применяется XOR с блоком открытого текста, а зашифрованный блок становится обратной связью для следующего шага. Поскольку при расшифровании используется то же преобразование и обратная связь берётся от зашифрованного текста, длина выходных данных совпадает с длиной входных.

#pagebreak()
#stp2024.heading_unnumbered[Заключение]

В ходе выполнения лабораторной работы было изучено теоретическое устройство стандарта шифрования СТБ 34.101.31-2011. Был реализован блочный шифр Belt на языке программирования Go, а также программные средства шифрования и расшифрования текстовых файлов в режимах простой замены (ECB) и гаммирования с обратной связью (CFB).

Проведённое тестирование показало корректность реализации: все операции шифрования и расшифрования корректно восстанавливают исходные данные, а результаты шифрования совпадают с контрольными векторами стандарта. Лавинный тест подтвердил высокую чувствительность алгоритма к изменениям входных данных.

Таким образом, поставленные цели и задачи были достигнуты. Реализация стандарта СТБ 34.101.31-2011 позволила получить практический опыт работы с современным белорусским стандартом симметричной блочной криптографии и понять принципы построения SP-сетей и режимов блочного шифрования.

#stp2024.appendix(type:[обязательное], title:[Листинг программного кода])[

  // TODO: вставить листинг исходного кода программы
  #stp2024.listing[Исходный код программы][
    ```

    package sym

import (
	"encoding/binary"
	"fmt"
	"math/bits"
)

const (
	beltBlockSize = 16
	beltKeySize   = 32
)

var sbox = [256]byte{
	0xB1, 0x94, 0xBA, 0xC8, 0x0A, 0x08, 0xF5, 0x3B, 0x36, 0x6D, 0x00, 0x8E, 0x58, 0x4A, 0x5D, 0xE4,
	0x85, 0x04, 0xFA, 0x9D, 0x1B, 0xB6, 0xC7, 0xAC, 0x25, 0x2E, 0x72, 0xC2, 0x02, 0xFD, 0xCE, 0x0D,
	0x5B, 0xE3, 0xD6, 0x12, 0x17, 0xB9, 0x61, 0x81, 0xFE, 0x67, 0x86, 0xAD, 0x71, 0x6B, 0x89, 0x0B,
	0x5C, 0xB0, 0xC0, 0xFF, 0x33, 0xC3, 0x56, 0xB8, 0x35, 0xC4, 0x05, 0xAE, 0xD8, 0xE0, 0x7F, 0x99,
	0xE1, 0x2B, 0xDC, 0x1A, 0xE2, 0x82, 0x57, 0xEC, 0x70, 0x3F, 0xCC, 0xF0, 0x95, 0xEE, 0x8D, 0xF1,
	0xC1, 0xAB, 0x76, 0x38, 0x9F, 0xE6, 0x78, 0xCA, 0xF7, 0xC6, 0xF8, 0x60, 0xD5, 0xBB, 0x9C, 0x4F,
	0xF3, 0x3C, 0x65, 0x7B, 0x63, 0x7C, 0x30, 0x6A, 0xDD, 0x4E, 0xA7, 0x79, 0x9E, 0xB2, 0x3D, 0x31,
	0x3E, 0x98, 0xB5, 0x6E, 0x27, 0xD3, 0xBC, 0xCF, 0x59, 0x1E, 0x18, 0x1F, 0x4C, 0x5A, 0xB7, 0x93,
	0xE9, 0xDE, 0xE7, 0x2C, 0x8F, 0x0C, 0x0F, 0xA6, 0x2D, 0xDB, 0x49, 0xF4, 0x6F, 0x73, 0x96, 0x47,
	0x06, 0x07, 0x53, 0x16, 0xED, 0x24, 0x7A, 0x37, 0x39, 0xCB, 0xA3, 0x83, 0x03, 0xA9, 0x8B, 0xF6,
	0x92, 0xBD, 0x9B, 0x1C, 0xE5, 0xD1, 0x41, 0x01, 0x54, 0x45, 0xFB, 0xC9, 0x5E, 0x4D, 0x0E, 0xF2,
	0x68, 0x20, 0x80, 0xAA, 0x22, 0x7D, 0x64, 0x2F, 0x26, 0x87, 0xF9, 0x34, 0x90, 0x40, 0x55, 0x11,
	0xBE, 0x32, 0x97, 0x13, 0x43, 0xFC, 0x9A, 0x48, 0xA0, 0x2A, 0x88, 0x5F, 0x19, 0x4B, 0x09, 0xA1,
	0x7E, 0xCD, 0xA4, 0xD0, 0x15, 0x44, 0xAF, 0x8C, 0xA5, 0x84, 0x50, 0xBF, 0x66, 0xD2, 0xE8, 0x8A,
	0xA2, 0xD7, 0x46, 0x52, 0x42, 0xA8, 0xDF, 0xB3, 0x69, 0x74, 0xC5, 0x51, 0xEB, 0x23, 0x29, 0x21,
	0xD4, 0xEF, 0xD9, 0xB4, 0x3A, 0x62, 0x28, 0x75, 0x91, 0x14, 0x10, 0xEA, 0x77, 0x6C, 0xDA, 0x1D,
}

type Belt struct {
	subkeys [8]uint32
}

func NewBelt(key []byte) (*Belt, error) {
	if len(key) != beltKeySize {
		return nil, fmt.Errorf("belt: key must be %d bytes, got %d", beltKeySize, len(key))
	}

	b := &Belt{}
	for i := 0; i < 8; i++ {
		b.subkeys[i] = binary.LittleEndian.Uint32(key[i*4 : (i+1)*4])
	}
	return b, nil
}

func (m *Belt) BlockSize() int { return beltBlockSize }

func (m *Belt) EncryptBlock(dst, src []byte) {
	if len(src) < beltBlockSize || len(dst) < beltBlockSize {
		panic("belt: block too short")
	}

	k := m.roundKeys()

	a := binary.LittleEndian.Uint32(src[0:4])
	b := binary.LittleEndian.Uint32(src[4:8])
	c := binary.LittleEndian.Uint32(src[8:12])
	d := binary.LittleEndian.Uint32(src[12:16])

	for i := 1; i <= 8; i++ {
		base := 7 * (i - 1)

		b ^= g5(a + k[base])
		c ^= g21(d + k[base+1])
		a -= g13(b + k[base+2])

		e := g21(b+c+k[base+3]) ^ uint32(i)
		b += e
		c -= e

		d += g13(c + k[base+4])
		b ^= g21(a + k[base+5])
		c ^= g5(d + k[base+6])

		a, b = b, a
		c, d = d, c
		b, c = c, b
	}

	binary.LittleEndian.PutUint32(dst[0:4], b)
	binary.LittleEndian.PutUint32(dst[4:8], d)
	binary.LittleEndian.PutUint32(dst[8:12], a)
	binary.LittleEndian.PutUint32(dst[12:16], c)
}

func (m *Belt) DecryptBlock(dst, src []byte) {
	if len(src) < beltBlockSize || len(dst) < beltBlockSize {
		panic("belt: block too short")
	}

	k := m.roundKeys()

	a := binary.LittleEndian.Uint32(src[8:12])
	b := binary.LittleEndian.Uint32(src[0:4])
	c := binary.LittleEndian.Uint32(src[12:16])
	d := binary.LittleEndian.Uint32(src[4:8])

	for i := 8; i >= 1; i-- {
		base := 7 * (i - 1)

		b, c = c, b
		c, d = d, c
		a, b = b, a

		c ^= g5(d + k[base+6])
		b ^= g21(a + k[base+5])
		d -= g13(c + k[base+4])

		e := g21(b+c+k[base+3]) ^ uint32(i)
		b -= e
		c += e

		a += g13(b + k[base+2])
		b ^= g5(a + k[base+0])
		c ^= g21(d + k[base+1])
	}

	binary.LittleEndian.PutUint32(dst[0:4], a)
	binary.LittleEndian.PutUint32(dst[4:8], b)
	binary.LittleEndian.PutUint32(dst[8:12], c)
	binary.LittleEndian.PutUint32(dst[12:16], d)
}

func g(x uint32, r int) uint32 {
	var y uint32
	for i := 0; i < 4; i++ {
		b := byte(x >> (8 * i))
		y |= uint32(sbox[b]) << (8 * i)
	}
	return bits.RotateLeft32(y, r)
}

func g5(x uint32) uint32  { return g(x, 5) }
func g13(x uint32) uint32 { return g(x, 13) }
func g21(x uint32) uint32 { return g(x, 21) }

func (m *Belt) roundKeys() [56]uint32 {
	var k [56]uint32
	for j := range k {
		k[j] = m.subkeys[j%8]
	}
	return k
}

package sym

import (
	"fmt"

	"github.com/pxddubny/CipherHub/internal/padding"
)

type ecb struct {
	bc BlockCipher
}

func NewECB(bc BlockCipher) Mode {
	return &ecb{bc: bc}
}

func (e *ecb) Encrypt(src []byte) []byte {
	bs := e.bc.BlockSize()
	padded := padding.Pad(src, bs)
	out := make([]byte, len(padded))

	for i := 0; i < len(padded); i += bs {
		e.bc.EncryptBlock(out[i:i+bs], padded[i:i+bs])
	}
	return out
}

func (e *ecb) Decrypt(src []byte) []byte {
	bs := e.bc.BlockSize()
	if len(src)%bs != 0 {
		panic(fmt.Sprintf("ecb: ciphertext length %d is not a multiple of block size %d", len(src), bs))
	}

	out := make([]byte, len(src))
	for i := 0; i < len(src); i += bs {
		e.bc.DecryptBlock(out[i:i+bs], src[i:i+bs])
	}
	return padding.Unpad(out)
}

package sym

import (
	"fmt"
)

type cfb struct {
	bc BlockCipher
	iv []byte
}

func NewCFB(bc BlockCipher, iv []byte) (Mode, error) {
	if len(iv) != bc.BlockSize() {
		return nil, fmt.Errorf("cfb: iv must be %d bytes, got %d", bc.BlockSize(), len(iv))
	}
	cp := make([]byte, len(iv))
	copy(cp, iv)
	return &cfb{bc: bc, iv: cp}, nil
}

func (c *cfb) Encrypt(src []byte) []byte {
	bs := c.bc.BlockSize()
	out := make([]byte, len(src))

	feedback := make([]byte, bs)
	copy(feedback, c.iv)

	gamma := make([]byte, bs)
	cipherBlock := make([]byte, bs)

	for i := 0; i < len(src); i += bs {
		c.bc.EncryptBlock(gamma, feedback)

		remaining := len(src) - i
		if remaining > bs {
			remaining = bs
		}

		for j := 0; j < remaining; j++ {
			cipherBlock[j] = src[i+j] ^ gamma[j]
			out[i+j] = cipherBlock[j]
		}

		copy(feedback, cipherBlock[:remaining])
	}

	return out
}

func (c *cfb) Decrypt(src []byte) []byte {
	bs := c.bc.BlockSize()
	out := make([]byte, len(src))

	feedback := make([]byte, bs)
	copy(feedback, c.iv)

	gamma := make([]byte, bs)
	cipherBlock := make([]byte, bs)

	for i := 0; i < len(src); i += bs {
		c.bc.EncryptBlock(gamma, feedback)

		remaining := len(src) - i
		if remaining > bs {
			remaining = bs
		}

		for j := 0; j < remaining; j++ {
			cipherBlock[j] = src[i+j]
			out[i+j] = src[i+j] ^ gamma[j]
		}

		copy(feedback, cipherBlock[:remaining])
	}

	return out
}

package sym

type BlockCipher interface {
    BlockSize() int
    EncryptBlock(dst, src []byte)
    DecryptBlock(dst, src []byte)
}

type Mode interface {
    Encrypt(src []byte) []byte
    Decrypt(src []byte) []byte
}
    ```
  ]
]