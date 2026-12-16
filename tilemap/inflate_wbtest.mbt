///|
fn inflate_raw_test(data : Bytes) -> Bytes raise MapError {
  let reader = BitReader::new(data)
  let out : Array[Byte] = []
  inflate_reader(reader, out, 64 * 1024 * 1024)
  Bytes::from_array(out)
}

///|
fn bytes_to_ascii(b : Bytes) -> String {
  String::from_array(
    Array::makei(b.length(), i => Int32::unsafe_to_char(b[i].to_int())),
  )
}

///|
test "RFC 4648 base64 test vectors" {
  let vectors = [
    ("", ""),
    ("Zg==", "f"),
    ("Zm8=", "fo"),
    ("Zm9v", "foo"),
    ("Zm9vYg==", "foob"),
    ("Zm9vYmE=", "fooba"),
    ("Zm9vYmFy", "foobar"),
    ("  Zm9v\nYmFy\r\t ", "foobar"),
  ]
  for v in vectors {
    let decoded = decode_base64(v.0)
    assert_eq(bytes_to_ascii(decoded), v.1)
  }
}

///|
test "RFC 1951 / 1950 / 1952 inflate test vectors" {
  // Empty payloads (zlib + gzip).
  assert_eq(inflate_zlib(decode_base64("eJwDAAAAAAE=")).length(), 0)
  assert_eq(
    inflate_gzip(decode_base64("H4sIAAAAAAAA/wMAAAAAAAAAAAA=")).length(),
    0,
  )
  // Stored block (raw deflate), fixed Huffman (zlib & gzip).
  let expected = "Hello, cocos2d.mbt! RFC 1951/1950/1952 test."
  assert_eq(
    bytes_to_ascii(
      inflate_raw_test(
        decode_base64(
          "ASwA0/9IZWxsbywgY29jb3MyZC5tYnQhIFJGQyAxOTUxLzE5NTAvMTk1MiB0ZXN0Lg==",
        ),
      ),
    ),
    expected,
  )
  assert_eq(
    bytes_to_ascii(
      inflate_zlib(
        decode_base64(
          "eJzzSM3JyddRSM5Pzi82StHLTSpRVAhyc1YwtDQ11AcSBiDCSKEktbhEDwArLwx3",
        ),
      ),
    ),
    expected,
  )
  assert_eq(
    bytes_to_ascii(
      inflate_gzip(
        decode_base64(
          "H4sIAAAAAAAA//NIzcnJ11FIzk/OLzZK0ctNKlFUCHJzVjC0NDXUBxIGIMJIoSS1uEQPAK6Hua0sAAAA",
        ),
      ),
    ),
    expected,
  )
  // Dynamic Huffman + overlapping LZ77 back-references + all 256 byte values.
  let dyn_zlib = inflate_zlib(
    decode_base64(
      "eNpzdHJ2cRwGOCQjVaGwNDM5WyGpKL88TyEtv0IhqzS3oFghvyy1SKEEKJ2TWFWpkJKfrqcwqnhU8ahiqitmYGRiZmFlY+fg5OLm4eXjFxAUEhYRFROXkJSSlpGVk1dQVFJWUVVT19DU0tbR1dM3MDQyNjE1M7ewtLK2sbWzdwBlZFc3dw9PL28fXz//gMCg4JDQsPCIyKjomNi4+ITEpOSU1LT0jMys7JzcvPyCwqLiktKy8orKquqa2rr6hsam5pbWtvaOzq7unt6+/gkTJ02eMnXa9BkzZ82eM3fe/AULFy1esnTZ8hUrV61es3bd+g0bN23esnXb9h07d+3es3ff/gMHDx0+cvTY8RMnT50+c/bc+QsXL12+cvXa9Rs3b92+c/fe/QcPHz1+8vTZ8xcvX71+8/bd+w8fP33+8vXb9x8/f/3+8/ff/5HufwBt33Yf",
    ),
  )
  let dyn_gzip = inflate_gzip(
    decode_base64(
      "H4sIAAAAAAAA/3N0cnZxHAY4JCNVobA0MzlbIakovzxPIS2/QiGrNLegWCG/LLVIoQQonZNYVamQkp+upzCqeFTxqGKqK2ZgZGJmYWVj5+Dk4ubh5eMXEBQSFhEVE5eQlJKWkZWTV1BUUlZRVVPX0NTS1tHV0zcwNDI2MTUzt7C0sraxtbN3AGVkVzd3D08vbx9fP/+AwKDgkNCw8IjIqOiY2Lj4hMSk5JTUtPSMzKzsnNy8/ILCouKS0rLyisqq6prauvqGxqbmlta29o7Oru6e3r7+CRMnTZ4yddr0GTNnzZ4zd978BQsXLV6ydNnyFStXrV6zdt36DRs3bd6yddv2HTt37d6zd9/+AwcPHT5y9NjxEydPnT5z9tz5CxcvXb5y9dr1Gzdv3b5z9979Bw8fPX7y9NnzFy9fvX7z9t37Dx8/ff7y9dv3Hz9//f7z99//ke5/ANBvgClMBgAA",
    ),
  )
  assert_eq(dyn_zlib.length(), 1612)
  assert_eq(dyn_zlib, dyn_gzip)
  // Verify the trailing 0..255 bytes are intact.
  for i in 0..<256 {
    assert_eq(dyn_zlib[1612 - 256 + i].to_int(), i)
  }
  // Gzip with FEXTRA + FNAME + FCOMMENT headers.
  let extras = inflate_gzip(
    decode_base64(
      "H4sIHAAAAAAA/wQAVEVTVGxheWVyLmJpbgB0aWxlZCBtYXAAS6/KLNBNrSgpSizWzc8GAD6XvqsOAAAA",
    ),
  )
  assert_eq(bytes_to_ascii(extras), "gzip-extras-ok")
}

///|
fn[T] raises(f : () -> T raise MapError) -> Bool {
  try {
    ignore(f())
    false
  } catch {
    _ => true
  }
}

///|
test "corrupt base64, zlib and gzip streams raise MapError" {
  // Invalid base64 char
  assert_true(raises(() => decode_base64("abc$")))
  // Bad zlib Adler-32 checksum (flip last byte)
  let good_zlib = decode_base64(
    "eJzzSM3JyddRSM5Pzi82StHLTSpRVAhyc1YwtDQ11AcSBiDCSKEktbhEDwArLwx3",
  )
  let bad_zlib_arr = good_zlib.to_array()
  bad_zlib_arr[bad_zlib_arr.length() - 1] = (bad_zlib_arr[bad_zlib_arr.length() -
  1].to_int() ^
  1).to_byte()
  assert_true(raises(() => inflate_zlib(Bytes::from_array(bad_zlib_arr))))
  // Bad gzip CRC-32 checksum (flip byte in trailer)
  let good_gzip = decode_base64(
    "H4sIAAAAAAAA//NIzcnJ11FIzk/OLzZK0ctNKlFUCHJzVjC0NDXUBxIGIMJIoSS1uEQPAK6Hua0sAAAA",
  )
  let bad_gzip_arr = good_gzip.to_array()
  bad_gzip_arr[bad_gzip_arr.length() - 5] = (bad_gzip_arr[bad_gzip_arr.length() -
  5].to_int() ^
  1).to_byte()
  assert_true(raises(() => inflate_gzip(Bytes::from_array(bad_gzip_arr))))
  // Exceeding max_output limit
  assert_true(raises(() => inflate_zlib(good_zlib, max_output=10)))
}

///|
test "genuine RFC 1951 BTYPE=10 dynamic Huffman zlib and gzip streams" {
  let z_raw = decode_base64(
    "eNrtkP9rzlEUx9VKKSKaiHgb03B62mf22LfG7AumVgvR5Nv9fJ7zbHf7PPc+u/c+2kYWkUUppZRSREREKaWUUkQTkZVSSilFRESU2t3Ir/sHPr+d9znv9zmnV6tCm9aqUTpCRjgBvZcNdNjNkbPoYc5b2IgVW4KInNTKF4ZVxrvysRhTQmXgZMw54b35guG/HbZOhDGn0NyvRE5G2FDIZnNCwRlmi7JN65oQ1KQDNG7paG+pD8qXQVgrOxVslzbO7w+lQ6Qz3uw0soZ7C6wcYnZ+aBHLHgYT/OOCoAmSoAh2/HqsVaff8D9thPHS9udCHf+L9hL6CAOEckJAqCCsJFQS0oRVhCpCNaGGsIiwhtBAWExYQigl7CIsJSxPoTVhl7BL2CXsEnYJuwnYTavYtv/8w48z0tsHLz7+PKt656HLT77Orttz5Oqz73NXR0PXX/ycvzZ7/ObI74XN8sStV39K1scnb7+eVLpRn7rzpqiszZy++3byivbCmXvvpqQ29529/35qsHXfuQcfpld2HLjw6NPMqh0HLw1/Ka7dffjK029z6sOj157/mNfAx268/LWgqWsU3NuJSQ==",
  )
  let g_raw = decode_base64(
    "H4sIAAAAAAAA/+2Q/2vOURTH1UopIpqIeBvTcHraZ/bYt8bsC6ZWC9Hk2/18nvNsd/s89z679z7aRhaRRSmllFJEREQppZRSRBORlVJKKUVERJTa3civ+wc+v533Oe/3OadXq0Kb1qpROkJGOAG9lw102M2Rs+hhzlvYiBVbgoic1MoXhlXGu/KxGFNCZeBkzDnhvfmC4b8dtk6EMafQ3K9ETkbYUMhmc0LBGWaLsk3rmhDUpAM0bulob6kPypdBWCs7FWyXNs7vD6VDpDPe7DSyhnsLrBxidn5oEcseBhP844KgCZKgCHb8eqxVp9/wP22E8dL250Id/4v2EvoIA4RyQkCoIKwkVBLShFWEKkI1oYawiLCG0EBYTFhCKCXsIiwlLE+hNWGXsEvYJewSdgm7CdhNq9i2//zDjzPS2wcvPv48q3rnoctPvs6u23Pk6rPvc1dHQ9df/Jy/Nnv85sjvhc3yxK1Xf0rWxydvv55UulGfuvOmqKzNnL77dvKK9sKZe++mpDb3nb3/fmqwdd+5Bx+mV3YcuPDo08yqHQcvDX8prt19+MrTb3Pqw6PXnv+Y18DHbrz8taCpaxSxIazN6AcAAA==",
  )
  // Verify the deflate block header actually uses BTYPE=10 (dynamic Huffman).
  assert_eq((z_raw[2].to_int() >> 1) & 3, 2)
  assert_eq((g_raw[10].to_int() >> 1) & 3, 2)
  let out_z = inflate_zlib(z_raw)
  let out_g = inflate_gzip(g_raw)
  assert_eq(out_z.length(), 2024)
  assert_eq(out_z, out_g)
  assert_eq(
    bytes_to_ascii(Bytes::from_array(out_z.to_array()[:64].to_owned())),
    "In MoonBit, data over objects keeps scenes, actions, render plan",
  )
  // Verify the trailing 128 varied bytes `(i * 37 + 13) % 256`.
  for i in 0..<128 {
    assert_eq(out_z[2024 - 128 + i].to_int(), (i * 37 + 13) % 256)
  }
}
