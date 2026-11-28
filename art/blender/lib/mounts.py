"""Named empties under the asset root: MOUNT_<name>, LIGHT_<name>, EMISSIVE_<slot>."""
import bpy


def _empty(root, name, loc, kind="ARROWS"):
    e = bpy.data.objects.new(name, None)
    e.empty_display_type = kind
    e.empty_display_size = 0.3
    e.location = loc
    e.parent = root
    root.users_collection[0].objects.link(e)
    return e


def mount(root, name, loc, accepts=(), max_footprint=None):
    e = _empty(root, f"MOUNT_{name}", loc)
    e["accepts"] = list(accepts)
    if max_footprint:
        e["maxFootprint"] = list(max_footprint)
    return e


def light(root, name, loc):
    return _empty(root, f"LIGHT_{name}", loc, "SPHERE")


def emissive(root, slot):
    return _empty(root, f"EMISSIVE_{slot}", (0, 0, 0), "PLAIN_AXES")
