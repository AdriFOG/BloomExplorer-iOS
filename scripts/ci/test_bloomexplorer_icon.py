"""Keep the native layered app icon selected and structurally valid."""
import json
from pathlib import Path
from xml.etree import ElementTree

root = Path(__file__).resolve().parents[2]
icon = root / "SolidSecViewer/BloomExplorerIcon.icon"
doc = json.loads((icon / "icon.json").read_text())
groups = doc["groups"]
assert 1 <= len(groups) <= 4, "Icon Composer supports at most four groups"
layers = [layer for group in groups for layer in group["layers"]]
assert len(layers) == 10
assert len({layer["image-name"] for layer in layers}) == 10
assert any(s.get("appearance") == "dark" and s["value"] == "system-dark" for s in doc["fill-specializations"])
assert doc["supported-platforms"]["squares"] == "shared"
for layer in layers:
    filename = layer["image-name"]
    assert Path(filename).name == filename
    svg = ElementTree.parse(icon / "Assets" / filename).getroot()
    assert svg.tag == "{http://www.w3.org/2000/svg}svg"
    assert svg.attrib["viewBox"] == "175 162 888 888"
    assert svg.attrib["width"] == svg.attrib["height"] == "1024"
    assert "url(#background)" not in ElementTree.tostring(svg, encoding="unicode")
    assert any(x.get("appearance") == "tinted" for x in layer["fill-specializations"])
assert [layer["image-name"] for layer in layers] == ["10_Mano.svg","09_Llave.svg","08_Casco.svg","07_Ojitos.svg","06_Oreja_derecha.svg","05_Carita.svg","04_Cuerpo.svg","03_Oreja_izquierda.svg","02_Carpeta_frontal.svg","01_Carpeta_trasera.svg"]
assert not next(x for x in layers if x["name"] == "Ojitos")["glass"]
assert all(x["glass"] for x in layers if x["name"] != "Ojitos")
pbx = (root / "SolidSecViewer.xcodeproj/project.pbxproj").read_text()
assert pbx.count("ASSETCATALOG_COMPILER_APPICON_NAME = BloomExplorerIcon;") == 2
assert 'lastKnownFileType = wrapper.icon; path = BloomExplorerIcon.icon;' in pbx
assert "A951 /* BloomExplorerIcon.icon in Resources */" in pbx
print("Layered Liquid Glass app icon: 10 layers, dark/tinted, target resource OK")
