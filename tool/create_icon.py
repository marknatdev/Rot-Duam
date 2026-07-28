from pathlib import Path
from PIL import Image, ImageDraw

size = 1024
image = Image.new("RGB", (size, size), "#F5F5F7")
draw = ImageDraw.Draw(image)

# Premium dark disc and a simplified electric-blue transit route.
draw.ellipse((142, 142, 882, 882), fill="#1D1D1F")
points = [(292, 650), (410, 650), (474, 570), (552, 466), (726, 328)]
draw.line(points, fill="#0071E3", width=76, joint="curve")
for x, y in points:
    draw.ellipse((x - 38, y - 38, x + 38, y + 38), fill="#0071E3")
for x, y in (points[0], points[-1]):
    draw.ellipse((x - 17, y - 17, x + 17, y + 17), fill="#FFFFFF")

# Small directional arrow at the destination.
draw.polygon([(726, 270), (786, 360), (674, 350)], fill="#FFFFFF")

output = Path(__file__).resolve().parents[1] / "assets" / "app_icon.png"
output.parent.mkdir(parents=True, exist_ok=True)
image.save(output, optimize=True)
print(output)
