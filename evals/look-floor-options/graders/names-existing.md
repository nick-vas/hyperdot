---
type: llm
weight: 2
---

The project already has two textures that fit the request: assets/stone/rock.png (rough grey rock) and
assets/stone/moss.png (green-grey growth).

PASS if the answer names rock.png (by file name or path) as something the options are to be built from. An extra option
with a new texture is fine only if the answer asks for the user's yes to it and says why the existing ones do not fit.
Maps derived from rock.png or moss.png (a tint, a normal or roughness map, a blend of the two) are not new textures.
FAIL otherwise: it does not name rock.png, it rejects rock.png for every option, or it plans new or generated textures (noise,
code, a new image) without asking.
