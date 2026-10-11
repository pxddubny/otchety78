"""
Ядро алгоритма ГОСТ 28147-89.
Блок 64 бита, ключ 256 бит, 32 раунда, сеть Фейстеля.
"""

SBOX = [
    [4, 10, 9, 2, 13, 8, 0, 14, 6, 11, 1, 12, 7, 15, 5, 3],
    [14, 11, 4, 12, 6, 13, 15, 10, 2, 3, 8, 1, 0, 7, 5, 9],
    [5, 8, 1, 13, 10, 3, 4, 2, 14, 15, 12, 7, 6, 0, 9, 11],
    [7, 13, 10, 1, 0, 8, 9, 15, 14, 4, 6, 12, 11, 2, 5, 3],
    [6, 12, 7, 1, 5, 15, 13, 8, 4, 10, 9, 14, 0, 3, 11, 2],
    [4, 11, 10, 0, 7, 2, 1, 13, 3, 6, 8, 5, 9, 12, 15, 14],
    [13, 11, 4, 1, 3, 15, 5, 9, 0, 10, 14, 7, 6, 8, 2, 12],
    [1, 15, 13, 0, 5, 7, 10, 4, 9, 2, 3, 14, 6, 11, 8, 12],
]

MASK32 = 0xFFFFFFFF


def _substitute(s: int) -> int:
    out = 0
    for i in range(8):
        nibble = (s >> (4 * i)) & 0xF
        out |= SBOX[i][nibble] << (4 * i)
    return out & MASK32


def _rotl11(x: int) -> int:
    return ((x << 11) | (x >> 21)) & MASK32


def _f(x: int, key: int) -> int:
    return _rotl11(_substitute((x + key) & MASK32))


def _key_schedule(key: bytes):
    assert len(key) == 32, "Ключ должен быть 32 байта (256 бит)"
    return [int.from_bytes(key[i * 4:i * 4 + 4], "little") for i in range(8)]


# Порядок подключей для 32 раундов:
# раунды 1..24:  K0 K1 K2 K3 K4 K5 K6 K7 (трижды)
# раунды 25..32: K7 K6 K5 K4 K3 K2 K1 K0
ENC_ORDER = [i % 8 for i in range(24)] + [7 - i for i in range(8)]
# DEC_ORDER — обратный порядок: раунды 1..8: K0..K7; 9..32: K7..K0 (трижды)
DEC_ORDER = [i for i in range(8)] + [7 - (i % 8) for i in range(24)]


def _crypt_rounds(n1: int, n2: int, keys, order):
    for k_idx in order:
        n1, n2 = n2 ^ _f(n1, keys[k_idx]), n1
    return n1, n2


def encrypt_block(block: bytes, key: bytes) -> bytes:
    assert len(block) == 8
    keys = _key_schedule(key)
    n1 = int.from_bytes(block[0:4], "little")
    n2 = int.from_bytes(block[4:8], "little")
    n1, n2 = _crypt_rounds(n1, n2, keys, ENC_ORDER)
    # Финальная перестановка: результат = N2 || N1 в little-endian
    return n2.to_bytes(4, "little") + n1.to_bytes(4, "little")


def decrypt_block(block: bytes, key: bytes) -> bytes:
    assert len(block) == 8
    keys = _key_schedule(key)
    n1 = int.from_bytes(block[0:4], "little")
    n2 = int.from_bytes(block[4:8], "little")
    n1, n2 = _crypt_rounds(n1, n2, keys, DEC_ORDER)
    return n2.to_bytes(4, "little") + n1.to_bytes(4, "little")



from gost89 import encrypt_block, decrypt_block

def _xor(a: bytes, b: bytes) -> bytes:
    return bytes(x ^ y for x, y in zip(a, b))

def _pad(data: bytes) -> bytes:
    """Добить нулями до кратности 8 байтам."""
    if len(data) % 8:
        data += b"\x00" * (8 - len(data) % 8)
    return data

def encrypt_ecb(data: bytes, key: bytes) -> bytes:
    data = _pad(data)
    out = b""
    for i in range(0, len(data), 8):
        out += encrypt_block(data[i:i + 8], key)
    return out

def decrypt_ecb(data: bytes, key: bytes) -> bytes:
    out = b""
    for i in range(0, len(data), 8):
        out += decrypt_block(data[i:i + 8], key)
    return out

def _gamma_block(iv: bytes, key: bytes, counter: int) -> bytes:
    """Блок гаммы: шифруем (IV + counter) в режиме простой замены."""
    sync = (int.from_bytes(iv, "little") + counter) & ((1 << 64) - 1)
    return encrypt_block(sync.to_bytes(8, "little"), key)


def encrypt_gamma(data: bytes, key: bytes, iv: bytes) -> bytes:
    data = _pad(data)
    out = b""
    for i, pos in enumerate(range(0, len(data), 8)):
        gamma = _gamma_block(iv, key, i)
        out += _xor(data[pos:pos + 8], gamma)
    return out

def decrypt_gamma(data: bytes, key: bytes, iv: bytes) -> bytes:
    return encrypt_gamma(data, key, iv)  # симметрично

def encrypt_gamma_cfb(data: bytes, key: bytes, iv: bytes) -> bytes:
    data = _pad(data)
    out = b""
    prev = iv
    for pos in range(0, len(data), 8):
        gamma = encrypt_block(prev, key)
        block = _xor(data[pos:pos + 8], gamma)
        out += block
        prev = block
    return out

def decrypt_gamma_cfb(data: bytes, key: bytes, iv: bytes) -> bytes:
    out = b""
    prev = iv
    for pos in range(0, len(data), 8):
        gamma = encrypt_block(prev, key)
        block = _xor(data[pos:pos + 8], gamma)
        out += block
        prev = data[pos:pos + 8]
    return out

def mac(data: bytes, key: bytes, iv: bytes) -> bytes:
    """32-битная имитоприставка."""
    data = _pad(data)
    prev = iv
    for pos in range(0, len(data), 8):
        block = _xor(data[pos:pos + 8], prev)
        prev = encrypt_block(block, key)
    return prev[:4]  # первые 32 бита
 