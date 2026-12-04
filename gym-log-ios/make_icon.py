# Draws the 1024x1024 app icon (dark tile, red dumbbell). Run from repo root.
from PIL import Image, ImageDraw
S=1024; im=Image.new("RGB",(S,S),(17,19,21)); d=ImageDraw.Draw(im)
red=(229,84,63); light=(236,238,236)
d.rounded_rectangle([250,488,774,536],radius=24,fill=light)            # bar
for x0 in (180,820-74):                                                # outer plates
    d.rounded_rectangle([x0,372,x0+74,652],radius=22,fill=red)
for x0 in (262,820-74-82+0):                                           # inner plates
    pass
d.rounded_rectangle([262,322,346,702],radius=24,fill=red)
d.rounded_rectangle([678,322,762,702],radius=24,fill=red)
d.rounded_rectangle([180,402,254,622],radius=20,fill=red)
d.rounded_rectangle([770,402,844,622],radius=20,fill=red)
im.save("ios/iOS/Assets.xcassets/AppIcon.appiconset/icon.png")
print("icon ok")
