"""Real JPEG/PNG/WebP decode tests; no mocked image decoder or Storage I/O."""
import hashlib
from io import BytesIO
import pathlib
import re
import sys
import unittest
from uuid import uuid4

from PIL import Image, PngImagePlugin, ImageFile

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / "server"))
from media_validation import (InvalidPhoto, MAX_BYTES, WIDTH, HEIGHT,
                              read_bounded, validate_photo, new_object_path)


def image(fmt="JPEG", size=(WIDTH, HEIGHT), mode="RGB", **options):
    out = BytesIO()
    with Image.new(mode, size, (112, 82, 61, 128) if mode == "RGBA" else (112, 82, 61)) as im:
        im.save(out, format=fmt, **options)
    return out.getvalue()


class ServerPhotoTests(unittest.TestCase):
    def assert_code(self, code, action):
        with self.assertRaises(InvalidPhoto) as ctx:
            action()
        self.assertEqual(str(ctx.exception), code)

    def test_01_real_jpeg_png_webp(self):
        for fmt, mime in (("JPEG","image/jpeg"),("PNG","image/png"),("WEBP","image/webp")):
            with self.subTest(fmt=fmt):
                raw=image(fmt)
                v=validate_photo(raw,mime)
                self.assertEqual(v.input_sha256,hashlib.sha256(raw).hexdigest())
                self.assertEqual(v.sha256,hashlib.sha256(v.body).hexdigest())
                self.assertEqual(v.size_bytes,len(v.body))
                self.assertLessEqual(v.size_bytes,MAX_BYTES)
                with Image.open(BytesIO(v.body)) as actual:
                    actual.load()
                    self.assertEqual(actual.size,(WIDTH,HEIGHT))
                    self.assertEqual(actual.format,fmt)

    def test_02_wrong_dimensions(self):
        self.assert_code("INVALID_DIMENSIONS",lambda:validate_photo(image(size=(897,1200)),"image/jpeg"))

    def test_03_spoofed_mime(self):
        self.assert_code("FORMAT_MISMATCH",lambda:validate_photo(image("PNG"),"image/jpeg"))

    def test_04_svg_and_unknown(self):
        self.assert_code("UNSUPPORTED_FORMAT",lambda:validate_photo(b"<svg/>","image/svg+xml"))

    def test_05_truncated(self):
        self.assert_code("INVALID_IMAGE",lambda:validate_photo(image()[:100],"image/jpeg"))

    def test_06_empty_and_size(self):
        self.assert_code("INVALID_BODY",lambda:validate_photo(b"","image/jpeg"))
        self.assert_code("INPUT_TOO_LARGE",lambda:validate_photo(b"x"*(MAX_BYTES+1),"image/jpeg"))

    def test_07_bounded_reader(self):
        self.assertEqual(read_bounded(BytesIO(b"x"*MAX_BYTES)),b"x"*MAX_BYTES)
        self.assert_code("INPUT_TOO_LARGE",lambda:read_bounded(BytesIO(b"x"*(MAX_BYTES+1))))
        self.assert_code("EMPTY_BODY",lambda:read_bounded(BytesIO()))

    def test_08_animated_webp(self):
        out=BytesIO()
        with Image.new("RGB",(WIDTH,HEIGHT),"red") as a, Image.new("RGB",(WIDTH,HEIGHT),"blue") as b:
            a.save(out,format="WEBP",save_all=True,append_images=[b],duration=100,loop=0)
        self.assert_code("ANIMATION_NOT_ALLOWED",lambda:validate_photo(out.getvalue(),"image/webp"))

    def test_09_metadata_and_trailer_removed(self):
        meta=PngImagePlugin.PngInfo()
        meta.add_text("Comment","private-asset-marker")
        raw=image("PNG",pnginfo=meta)+b"private-trailing-marker"
        v=validate_photo(raw,"image/png")
        self.assertNotIn(b"private-asset-marker",v.body)
        self.assertNotIn(b"private-trailing-marker",v.body)
        self.assertNotEqual(v.sha256,v.input_sha256)

    def test_10_alpha_preserved(self):
        v=validate_photo(image("PNG",mode="RGBA"),"image/png")
        with Image.open(BytesIO(v.body)) as actual:
            self.assertEqual(actual.getpixel((0,0)),(112,82,61,128))

    def test_11_orientation(self):
        exif=Image.Exif()
        exif[274]=6
        self.assert_code("INVALID_ORIENTATION",lambda:validate_photo(image(exif=exif),"image/jpeg"))

    def test_12_path(self):
        v=validate_photo(image(),"image/jpeg")
        p=str(uuid4())
        a,b=new_object_path(p,v),new_object_path(p,v)
        self.assertNotEqual(a,b)
        self.assertRegex(a,rf"^products/{p}/[0-9a-f]{{8}}-[0-9a-f]{{4}}-4[0-9a-f]{{3}}-[89ab][0-9a-f]{{3}}-[0-9a-f]{{12}}[.]jpg$")
        for invalid in ("../x",p.upper(),"00000000-0000-0000-0000-000000000000"):
            self.assert_code("INVALID_PRODUCT",lambda:new_object_path(invalid,v))

    def test_13_permissive_decoder_disabled(self):
        before=ImageFile.LOAD_TRUNCATED_IMAGES
        try:
            ImageFile.LOAD_TRUNCATED_IMAGES=True
            with self.assertRaises(RuntimeError):
                validate_photo(image(),"image/jpeg")
        finally:
            ImageFile.LOAD_TRUNCATED_IMAGES=before

    def test_14_dimension_bomb_before_pixel_load(self):
        # Tiny valid header with a large declared width; header must be rejected.
        import struct,zlib
        raw=bytearray(image("PNG"))
        raw[16:20]=struct.pack(">I",50000)
        raw[29:33]=struct.pack(">I",zlib.crc32(raw[12:29]) & 0xffffffff)
        self.assert_code("INVALID_DIMENSIONS",lambda:validate_photo(bytes(raw),"image/png"))


if __name__=="__main__":
    unittest.main(verbosity=2)
