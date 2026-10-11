package main

import (
	"bytes"
	"crypto/rand"
	"encoding/binary"
	"fmt"
	"io"
	"os"
)

type Cipher interface {
	Encrypt(plain []byte) []byte
	Decrypt(cipher []byte) []byte
}

var sBox = [8][16]byte{
	{4, 10, 9, 2, 13, 8, 0, 14, 6, 11, 1, 12, 7, 15, 5, 3},
	{14, 11, 4, 12, 6, 13, 15, 10, 2, 3, 8, 1, 0, 7, 5, 9},
	{5, 8, 1, 13, 10, 3, 4, 2, 14, 15, 12, 7, 6, 0, 9, 11},
	{7, 13, 10, 1, 0, 8, 9, 15, 14, 4, 6, 12, 11, 2, 5, 3},
	{6, 12, 7, 1, 5, 15, 13, 8, 4, 10, 9, 14, 0, 3, 11, 2},
	{4, 11, 10, 0, 7, 2, 1, 13, 3, 6, 8, 5, 9, 12, 15, 14},
	{13, 11, 4, 1, 3, 15, 5, 9, 0, 10, 14, 7, 6, 8, 2, 12},
	{1, 15, 13, 0, 5, 7, 10, 4, 9, 2, 3, 14, 6, 11, 8, 12},
}

func rotLeft32(x uint32, n uint) uint32 {
	return (x << n) | (x >> (32 - n))
}

func addMod32(a, b uint32) uint32 {
	return a + b
}

func substitute32(x uint32) uint32 {
	var res uint32

	for i := 0; i < 8; i++ {
		val := byte((x >> (4 * i)) & 0xF)
		val = sBox[i][val]
		res |= uint32(val) << (4 * i)
	}

	return res
}


func roundFunc(block [2]uint32, key uint32) [2]uint32 {
	n1, n2 := block[0], block[1]

	sum := addMod32(n2, key)
	sum = substitute32(sum)
	sum = rotLeft32(sum, 11)

	n1 ^= sum

	return [2]uint32{n2, n1}
}

func gostEncryptBlock(block [8]byte, key [32]byte) [8]byte {
	var k [8]uint32

	for i := 0; i < 8; i++ {
		k[i] = binary.LittleEndian.Uint32(
			key[i*4 : (i+1)*4],
		)
	}

	n1 := binary.LittleEndian.Uint32(block[0:4])
	n2 := binary.LittleEndian.Uint32(block[4:8])

	round := [2]uint32{n1, n2}

	order := []int{
		0, 1, 2, 3, 4, 5, 6, 7,
		0, 1, 2, 3, 4, 5, 6, 7,
		0, 1, 2, 3, 4, 5, 6, 7,
		7, 6, 5, 4, 3, 2, 1, 0,
	}

	for i := 0; i < 32; i++ {
		round = roundFunc(round, k[order[i]])
	}

	var result [8]byte

	binary.LittleEndian.PutUint32(result[0:4], round[1])
	binary.LittleEndian.PutUint32(result[4:8], round[0])

	return result
}

// ---------- Расшифрование одного блока ----------

func gostDecryptBlock(block [8]byte, key [32]byte) [8]byte {
	var k [8]uint32

	for i := 0; i < 8; i++ {
		k[i] = binary.LittleEndian.Uint32(
			key[i*4 : (i+1)*4],
		)
	}

	n1 := binary.LittleEndian.Uint32(block[0:4])
	n2 := binary.LittleEndian.Uint32(block[4:8])

	round := [2]uint32{n1, n2}

	order := []int{
		0, 1, 2, 3, 4, 5, 6, 7,
		7, 6, 5, 4, 3, 2, 1, 0,
		7, 6, 5, 4, 3, 2, 1, 0,
		7, 6, 5, 4, 3, 2, 1, 0,
	}

	for i := 0; i < 32; i++ {
		round = roundFunc(round, k[order[i]])
	}

	var result [8]byte

	binary.LittleEndian.PutUint32(result[0:4], round[1])
	binary.LittleEndian.PutUint32(result[4:8], round[0])

	return result
}

// ============================================================
// ECB
// ============================================================

type ECBCipher struct {
	key [32]byte
}

func NewECBCipher(key [32]byte) *ECBCipher {
	return &ECBCipher{
		key: key,
	}
}

func (c *ECBCipher) Encrypt(plain []byte) []byte {
	padded := pkcs7Pad(plain, 8)
	out := make([]byte, len(padded))

	for i := 0; i < len(padded); i += 8 {
		block := gostEncryptBlock(
			[8]byte(padded[i:i+8]),
			c.key,
		)

		copy(out[i:i+8], block[:])
	}

	return out
}

func (c *ECBCipher) Decrypt(cipher []byte) []byte {
	if len(cipher)%8 != 0 {
		panic("неверная длина зашифрованных данных")
	}

	out := make([]byte, len(cipher))

	for i := 0; i < len(cipher); i += 8 {
		block := gostDecryptBlock(
			[8]byte(cipher[i:i+8]),
			c.key,
		)

		copy(out[i:i+8], block[:])
	}

	return pkcs7Unpad(out)
}


// ============================================================
// Gamma
// ============================================================

type GammaCipher struct {
	key  [32]byte
	sync [8]byte
}

func NewGammaCipher(key [32]byte, sync [8]byte) *GammaCipher {
	return &GammaCipher{
		key:  key,
		sync: sync,
	}
}

func (c *GammaCipher) Encrypt(plain []byte) []byte {
	return c.crypt(plain)
}

func (c *GammaCipher) Decrypt(cipher []byte) []byte {
	return c.crypt(cipher)
}

func (c *GammaCipher) crypt(input []byte) []byte {
	out := make([]byte, len(input))

	n1 := binary.LittleEndian.Uint32(c.sync[0:4])
	n2 := binary.LittleEndian.Uint32(c.sync[4:8])

	for blockIdx := 0; blockIdx < len(input); {
		state := [8]byte{}

		binary.LittleEndian.PutUint32(state[0:4], n1)
		binary.LittleEndian.PutUint32(state[4:8], n2)

		gamma := gostEncryptBlock(state, c.key)

		remaining := len(input) - blockIdx
		if remaining > 8 {
			remaining = 8
		}

		for i := 0; i < remaining; i++ {
			out[blockIdx+i] = input[blockIdx+i] ^ gamma[i]
		}

		blockIdx += remaining

		n1++
		if n1 == 0 {
			n2++
		}
	}

	return out
}

// ============================================================
// CFB
// ============================================================

type CFBCipher struct {
	key  [32]byte
	sync [8]byte
}

func NewCFBCipher(key [32]byte, sync [8]byte) *CFBCipher {
	return &CFBCipher{
		key:  key,
		sync: sync,
	}
}

func (c *CFBCipher) Encrypt(plain []byte) []byte {
	out := make([]byte, len(plain))

	n1 := binary.LittleEndian.Uint32(c.sync[0:4])
	n2 := binary.LittleEndian.Uint32(c.sync[4:8])

	for i := 0; i < len(plain); i += 8 {
		state := [8]byte{}

		binary.LittleEndian.PutUint32(state[0:4], n1)
		binary.LittleEndian.PutUint32(state[4:8], n2)

		gamma := gostEncryptBlock(state, c.key)

		remaining := len(plain) - i
		if remaining > 8 {
			remaining = 8
		}

		var cipherBlock [8]byte

		for j := 0; j < remaining; j++ {
			cipherBlock[j] = plain[i+j] ^ gamma[j]
			out[i+j] = cipherBlock[j]
		}

		n1 = binary.LittleEndian.Uint32(cipherBlock[0:4])
		n2 = binary.LittleEndian.Uint32(cipherBlock[4:8])
	}

	return out
}

func (c *CFBCipher) Decrypt(cipher []byte) []byte {
	out := make([]byte, len(cipher))

	n1 := binary.LittleEndian.Uint32(c.sync[0:4])
	n2 := binary.LittleEndian.Uint32(c.sync[4:8])

	for i := 0; i < len(cipher); i += 8 {
		state := [8]byte{}

		binary.LittleEndian.PutUint32(state[0:4], n1)
		binary.LittleEndian.PutUint32(state[4:8], n2)

		gamma := gostEncryptBlock(state, c.key)

		remaining := len(cipher) - i
		if remaining > 8 {
			remaining = 8
		}

		var cipherBlock [8]byte

		for j := 0; j < remaining; j++ {
			cipherBlock[j] = cipher[i+j]
			out[i+j] = cipher[i+j] ^ gamma[j]
		}

		n1 = binary.LittleEndian.Uint32(cipherBlock[0:4])
		n2 = binary.LittleEndian.Uint32(cipherBlock[4:8])
	}

	return out
}

// ============================================================
// MAC
// ============================================================

func GenerateMAC(data []byte, key [32]byte) uint32 {
	padded := make([]byte, ((len(data)+7)/8)*8)
	copy(padded, data)

	var block [8]byte

	for i := 0; i < len(padded); i += 8 {
		for j := 0; j < 8; j++ {
			block[j] ^= padded[i+j]
		}

		block = gostEncryptBlock(block, key)
	}

	return binary.LittleEndian.Uint32(block[0:4])
}

// ============================================================
// PKCS#7
// ============================================================

func pkcs7Pad(data []byte, blockSize int) []byte {
	padding := blockSize - len(data)%blockSize
	padText := bytes.Repeat([]byte{byte(padding)}, padding)

	return append(data, padText...)
}

func pkcs7Unpad(data []byte) []byte {
	if len(data) == 0 {
		return data
	}

	padding := int(data[len(data)-1])

	if padding > len(data) {
		panic("неверное дополнение")
	}

	return data[:len(data)-padding]
}

// ============================================================
// Работа с файлами
// ============================================================

func readFile(name string) ([]byte, error) {
	f, err := os.Open(name)
	if err != nil {
		return nil, err
	}

	defer f.Close()

	return io.ReadAll(f)
}

func writeFile(name string, data []byte) error {
	return os.WriteFile(name, data, 0644)
}

func generateSync() ([8]byte, error) {
    var sync [8]byte

    _, err := rand.Read(sync[:])
    if err != nil {
        return sync, err
    }

    return sync, nil
}

// ============================================================
// main
// ============================================================

func main() {
	key := [32]byte{
		0x01, 0x23, 0x45, 0x67, 0x89, 0xAB, 0xCD, 0xEF,
		0xFE, 0xDC, 0xBA, 0x98, 0x76, 0x54, 0x32, 0x10,
		0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77,
		0x88, 0x99, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF,
	}

	sync, err := generateSync()
	if err != nil {
			fmt.Println("Ошибка генерации синхропосылки:", err)
			return
	}

	fmt.Printf("Sync: %x\n", sync)

	plain, err := readFile("input.txt")
	if err != nil {
		fmt.Println("Ошибка чтения файла:", err)
		return
	}

	// Создаём реализации интерфейса Cipher.

	var ecb Cipher = NewECBCipher(key)
	var gamma Cipher = NewGammaCipher(key, sync)
	var cfb Cipher = NewCFBCipher(key, sync)

	// ECB

	encECB := ecb.Encrypt(plain)
	_ = writeFile("enc_ecb.bin", encECB)

	decECB := ecb.Decrypt(encECB)
	_ = writeFile("dec_ecb.txt", decECB)

	// Gamma

	encGamma := gamma.Encrypt(plain)
	_ = writeFile("enc_gamma.bin", encGamma)

	decGamma := gamma.Decrypt(encGamma)
	_ = writeFile("dec_gamma.txt", decGamma)

	// CFB

	encCFB := cfb.Encrypt(plain)
	_ = writeFile("enc_cfb.bin", encCFB)

	decCFB := cfb.Decrypt(encCFB)
	_ = writeFile("dec_cfb.txt", decCFB)

	// MAC

	mac := GenerateMAC(plain, key)

	fmt.Printf("Имитоприставка: 0x%08X\n", mac)
	fmt.Println("Все операции завершены. Проверьте созданные файлы.")
}