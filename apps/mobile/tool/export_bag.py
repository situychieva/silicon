# /// script
# requires-python = ">=3.12,<3.13"
# dependencies = [
#   "ultralytics==8.4.250", "torch==2.16.0", "onnx==1.24.0",
#   "clip @ git+https://github.com/ultralytics/CLIP.git@7ffa84b3bfa40c42ecc1c77147a855e69cb2dd40",
# ]
# ///
"""Build the offline bag detector or the separate --catalog box model."""
from argparse import ArgumentParser
from hashlib import sha256
from pathlib import Path
import os
from urllib.request import urlretrieve

import onnx
from onnx import TensorProto as T, helper as h

assets = Path(__file__).resolve().parents[1] / "assets/models"
cache = assets.parents[3] / ".context/tmp/yoloe"
cache.mkdir(parents=True, exist_ok=True)
os.chdir(cache)
os.environ["YOLO_CONFIG_DIR"] = str(cache)
os.environ["YOLO_AUTOINSTALL"] = "false"
from ultralytics import YOLOE

parser = ArgumentParser(description=__doc__)
parser.add_argument("--catalog", action="store_true")
catalog = parser.parse_args().catalog

for filename, digest in [
    ("yoloe-26n-seg.pt", "1741c1f8da3cea47e2c01829c334a50dc0b9bbd05e685b90a3ce84fae32c8c1b"),
    ("mobileclip2_b.ts", "35d7f213e4d75f38514e4656ad3cb91158bd33e3805d8ac349f23b186f66982f"),
]:
    if not Path(filename).exists():
        urlretrieve(f"https://github.com/ultralytics/assets/releases/download/v8.4.0/{filename}", filename)
    if sha256(Path(filename).read_bytes()).hexdigest() != digest:
        raise ValueError(f"Unexpected checksum for {filename}")

# Class order is part of the contract with yolo_bag_detector.dart.
model = YOLOE("yoloe-26n-seg.pt")
model.set_classes([
    "bottle", "can", "carton of milk", "juice carton", "sauce cup", "printed lid",
    "packaged food", "food container", "food wrapper", "snack packet", "takeout box",
] if catalog else ["open paper bag", "hand with fingers"])
path = model.export(format="onnx", imgsz=640, opset=17, device="cpu",
                    simplify=False, max_det=16, nms=False)
net = onnx.load(path)
g = net.graph
# Keep the phone's platform channel small. Normalize planar bytes and decode
# the 32 prototype coefficients inside ORT. Dart clips each mask to its box.
g.input[0].name = "rgb"
g.input[0].type.tensor_type.elem_type = T.UINT8
g.initializer.extend([
    h.make_tensor("scale255", T.FLOAT, [], [255]),
    h.make_tensor("zero", T.FLOAT, [], [0]),
    h.make_tensor("sizes", T.INT64, [2], [6, 32]),
    h.make_tensor("flat_shape", T.INT64, [3], [1, 32, 160 * 160]),
])
g.node.insert(0, h.make_node("Cast", ["rgb"], ["floats"], to=T.FLOAT))
g.node.insert(1, h.make_node("Div", ["floats", "scale255"], ["images"]))
g.node.extend([
    h.make_node("Split", ["output0", "sizes"], ["boxes", "coeffs"], axis=2),
    h.make_node("Reshape", ["output1", "flat_shape"], ["prototypes"]),
    h.make_node("MatMul", ["coeffs", "prototypes"], ["logits"]),
    h.make_node("Greater", ["logits", "zero"], ["binary"]),
    h.make_node("Cast", ["binary"], ["masks"], to=T.UINT8),
])
del g.output[:]
g.output.extend([
    h.make_tensor_value_info("boxes", T.FLOAT, [1, 16, 6]),
    h.make_tensor_value_info("masks", T.UINT8, [1, 16, 160 * 160]),
])
if catalog:
    # Still photos only need the boxes. Drop the mask decoder and prototypes.
    net = onnx.utils.Extractor(net).extract_model(["rgb"], ["boxes"])
onnx.checker.check_model(net, full_check=True)
onnx.save(net, assets / ("yoloe_26n_catalog_v1.onnx" if catalog else "yoloe_26n_bag_v2.onnx"))
