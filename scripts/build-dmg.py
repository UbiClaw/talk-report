"""Write the drag-to-Applications volume and its Finder layout."""
from filecmp import cmp
from pathlib import Path
import sys


sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "shared/dmg"))
from layout import finder_layout, icon_locations, WINDOW_ORIGIN, WINDOW_SIZE

import dmgbuild
from ds_store import DSStore
from mac_alias import Alias

# Keep the installer distinct from the earlier "Talk Report" volume.
VOLUME_NAME = "Talk Report Installer"
ICON_LOCATIONS = icon_locations("Talk Report.app")


def build(app: Path, background: Path, image: Path) -> None:
    dmgbuild.build_dmg(str(image), VOLUME_NAME, settings={
        "format": "UDZO",
        "filesystem": "HFS+",
        "files": [str(app)],
        "symlinks": {"Applications": "/Applications"},
        "background": str(background),
        **finder_layout(app.name),
        "default_view": "icon-view",
        "include_list_view_settings": False,
        "show_icon_preview": False,
    }, lookForHiDPI=False)


def verify(volume: Path, background: Path) -> None:
    packaged_background = volume / ".background.tiff"
    if not packaged_background.is_file() or not cmp(background, packaged_background, shallow=False):
        raise SystemExit("DMG 설치 배경이 빌드한 이미지와 일치하지 않습니다.")
    with DSStore.open(str(volume / ".DS_Store"), "r") as store:
        view = store["."]["icvp"]
        if view["backgroundType"] != 2 or not view["backgroundImageAlias"]:
            raise SystemExit("Finder의 DMG 설치 배경이 설정되지 않았습니다.")
        alias = Alias.from_bytes(view["backgroundImageAlias"])
        target = Alias.from_bytes(Alias.for_file(str(packaged_background.resolve())).to_bytes())
        if (alias.volume.name != VOLUME_NAME or alias.volume.name != target.volume.name
                or alias.volume.creation_date != target.volume.creation_date
                or alias.target.posix_path != target.target.posix_path
                or alias.target.cnid != target.target.cnid):
            raise SystemExit("Finder의 설치 배경 링크가 이 DMG를 가리키지 않습니다.")
        x, y = WINDOW_ORIGIN
        width, height = WINDOW_SIZE
        if store["."]["bwsp"]["WindowBounds"] != f"{{{{{x}, {y}}}, {{{width}, {height}}}}}":
            raise SystemExit("DMG 설치 창 크기 또는 위치가 올바르지 않습니다.")
        for name, position in ICON_LOCATIONS.items():
            if store[name]["Iloc"] != position:
                raise SystemExit(f"DMG 아이콘 위치가 올바르지 않습니다: {name}")


if __name__ == "__main__":
    if len(sys.argv) == 5 and sys.argv[1] == "build":
        build(*(Path(value) for value in sys.argv[2:]))
    elif len(sys.argv) == 4 and sys.argv[1] == "verify":
        verify(*(Path(value) for value in sys.argv[2:]))
    else:
        raise SystemExit("usage: build-dmg.py build APP BACKGROUND DMG | verify VOLUME BACKGROUND")
