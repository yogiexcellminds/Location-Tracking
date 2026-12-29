"""Trip names, trip photos and profile pictures: who may see them, and what is kept."""

import io
import uuid
from datetime import timedelta
from pathlib import Path

import pytest
from conftest import Phone, point
from PIL import Image
from test_portal import Portal, world  # noqa: F401
from test_trips import MORNING, drive

from app.config import get_settings
from app.services import photos


def picture(kind="JPEG", size=(1200, 800), colour="teal", **options) -> bytes:
    file = io.BytesIO()
    Image.new("RGB", size, colour).save(file, kind, **options)
    return file.getvalue()


def files() -> list[Path]:
    return [f for f in Path(get_settings().photo_folder).rglob("*") if f.is_file()]


@pytest.fixture(autouse=True)
def no_files():
    for file in files():
        file.unlink()


@pytest.fixture
def phones(client, world):  # noqa: F811
    """asha (Pune, below West) and ravi (South)."""
    return {name: Phone(client, name) for name in ("asha", "ravi")}


def put(phone, path, content=None, **headers):
    content = picture() if content is None else content
    return phone.client.put(path, content=content, headers=phone.headers | headers)


def get(phone, path):
    return phone.client.get(path, headers=phone.headers)


def delete(phone, path):
    return phone.client.delete(path, headers=phone.headers)


def add(phone, trip, content=None) -> str:
    photo = str(uuid.uuid4())
    reply = put(phone, f"/mobile/trips/{trip}/photos/{photo}", content)
    assert reply.status_code == 204, reply.text
    return photo


def ids(phone, trip):
    return [p["photo_id"] for p in get(phone, f"/mobile/trips/{trip}").json()["photos"]]


def rename(phone, trip, name):
    return phone.client.patch(f"/mobile/trips/{trip}", json={"name": name}, headers=phone.headers)


# Names


def test_a_new_name_shows_everywhere_and_changes_nothing_else(client, phones):
    asha = phones["asha"]
    trip = drive(asha, MORNING)
    before = get(asha, f"/mobile/trips/{trip}").json()
    points = Portal(client, "boss").get(f"/trips/{trip}").json()["points"]
    assert before["name"] == "Trip, 25 Dec 2025, 7:10 AM"
    assert rename(asha, trip, "  Visit   to\nMehta & Sons ").status_code == 204

    after = get(asha, f"/mobile/trips/{trip}").json()
    assert after == before | {"name": "Visit to Mehta & Sons"}
    assert before["distance_m"] > 0
    detail = Portal(client, "boss").get(f"/trips/{trip}").json()
    assert (detail["name"], detail["points"]) == ("Visit to Mehta & Sons", points)
    names = [t["name"] for t in Portal(client, "boss").get("/trips").json()["items"]]
    assert "Visit to Mehta & Sons" in names


def test_a_trip_can_be_named_while_it_runs_and_live_shows_it(client, phones, start_time):
    trip = phones["asha"].start(start_time)
    assert rename(phones["asha"], trip, "Morning round").status_code == 204
    phones["asha"].batch("/locations/batch", [point(start_time)], trip)
    rows = Portal(client, "boss").get("/live").json()["items"]
    row = next(r for r in rows if r["trip_id"] == trip)
    assert (row["trip_name"], row["photo_id"]) == ("Morning round", None)


def test_the_live_page_lists_only_people_who_are_tracking(client, phones, start_time):
    phones["asha"].start(start_time)
    boss, manager = Portal(client, "boss"), Portal(client, "mira")

    def names(portal, **filters):
        return {r["engineer"] for r in portal.get("/live", **filters).json()["items"]}

    everyone = names(boss)
    tracking = names(boss, tracking=True)
    assert "Asha" in tracking <= everyone
    listed = boss.get("/live", tracking=True).json()["items"]
    assert all(row["trip_id"] and row["trip_started_at"] for row in listed)
    assert "Ravi" not in names(manager, tracking=True)


@pytest.mark.parametrize("name", ["", "   ", "\n\t", "\u200b\u200b", "x" * 61, "a\x00b", None])
def test_bad_names_are_refused(phones, name):
    trip = drive(phones["asha"], MORNING)
    assert rename(phones["asha"], trip, name).status_code == 422
    assert get(phones["asha"], f"/mobile/trips/{trip}").json()["name"].startswith("Trip, ")


def test_sixty_characters_are_allowed(phones):
    trip = drive(phones["asha"], MORNING)
    assert rename(phones["asha"], trip, "य" * 60).status_code == 204


def test_nobody_renames_another_persons_trip(phones):
    trip = drive(phones["asha"], MORNING)
    assert rename(phones["ravi"], trip, "Mine").status_code == 404


# Trip photos


def test_photos_are_shown_in_the_app_and_portal(client, phones):
    asha = phones["asha"]
    trip = drive(asha, MORNING)
    photo = add(asha, trip)
    shown = get(asha, f"/mobile/trips/{trip}").json()["photos"]
    assert [(p["photo_id"], p["width"], p["height"]) for p in shown] == [(photo, 1200, 800)]
    assert Portal(client, "boss").get(f"/trips/{trip}").json()["photos"] == shown
    for reply in (
        get(asha, f"/mobile/photos/{photo}"),
        Portal(client, "boss").get(f"/trips/{trip}/photos/{photo}"),
    ):
        assert reply.headers["content-type"] == "image/jpeg"
        assert reply.headers["cache-control"] == "private, no-store"
        assert Image.open(io.BytesIO(reply.content)).size == (1200, 800)
    small = Portal(client, "boss").get(f"/trips/{trip}/photos/{photo}", small=True)
    assert max(Image.open(io.BytesIO(small.content)).size) == 320


def test_sending_a_photo_again_does_not_add_a_second_one(phones):
    trip = drive(phones["asha"], MORNING)
    path = f"/mobile/trips/{trip}/photos/{uuid.uuid4()}"
    assert [put(phones["asha"], path).status_code for _ in range(3)] == [204, 204, 204]
    assert len(ids(phones["asha"], trip)) == 1
    assert len(files()) == 2


def test_a_trip_has_at_most_ten_photos(phones):
    asha = phones["asha"]
    trip = drive(asha, MORNING)
    added = [add(asha, trip) for _ in range(10)]
    extra = f"/mobile/trips/{trip}/photos/{uuid.uuid4()}"
    assert put(asha, extra).json()["error"]["code"] == "TOO_MANY_PHOTOS"
    # A repeated upload of the tenth is not an eleventh.
    assert put(asha, f"/mobile/trips/{trip}/photos/{added[-1]}").status_code == 204
    assert delete(asha, f"/mobile/photos/{added[0]}").status_code == 204
    assert put(asha, extra).status_code == 204


def test_a_deleted_photo_is_gone_and_a_late_retry_does_not_bring_it_back(client, phones):
    asha = phones["asha"]
    trip = drive(asha, MORNING)
    photo = add(asha, trip)
    assert delete(asha, f"/mobile/photos/{photo}").status_code == 204
    assert files() == []
    assert put(asha, f"/mobile/trips/{trip}/photos/{photo}").status_code == 204
    assert ids(asha, trip) == []
    assert get(asha, f"/mobile/photos/{photo}").status_code == 404
    assert Portal(client, "boss").get(f"/trips/{trip}/photos/{photo}").status_code == 404
    assert delete(asha, f"/mobile/photos/{photo}").status_code == 404


def test_nobody_reaches_another_persons_photos(client, phones):
    asha, ravi = phones["asha"], phones["ravi"]
    trip, other = drive(asha, MORNING), drive(ravi, MORNING)
    photo = add(asha, trip)
    assert get(ravi, f"/mobile/photos/{photo}").status_code == 404
    assert delete(ravi, f"/mobile/photos/{photo}").status_code == 404
    assert put(ravi, f"/mobile/trips/{trip}/photos/{uuid.uuid4()}").status_code == 404
    # Nor can they replace the file by using its ID.
    before = get(asha, f"/mobile/photos/{photo}").content
    assert put(ravi, f"/mobile/trips/{other}/photos/{photo}").status_code == 409
    assert put(ravi, f"/mobile/profile/photo/{photo}").status_code == 409
    assert get(asha, f"/mobile/photos/{photo}").content == before
    # An engineer has no portal, and a stranger has nothing.
    assert get(ravi, f"/trips/{trip}/photos/{photo}").status_code == 403
    assert client.get(f"/mobile/photos/{photo}").status_code == 401
    assert client.get(f"/trips/{trip}/photos/{photo}").status_code == 401


def test_managers_see_photos_of_their_regions_only(client, phones):
    asha, ravi = phones["asha"], phones["ravi"]
    west, south = drive(asha, MORNING), drive(ravi, MORNING)
    inside, outside = add(asha, west), add(ravi, south)
    manager = Portal(client, "mira")
    assert manager.get(f"/trips/{west}/photos/{inside}").status_code == 200
    assert manager.get(f"/trips/{south}/photos/{outside}").status_code == 404
    # A visible trip is no way to somebody else's photo.
    assert manager.get(f"/trips/{west}/photos/{outside}").status_code == 404


# Profile pictures


def test_a_profile_picture_appears_changes_and_goes(client, phones):
    asha = phones["asha"]
    boss = Portal(client, "boss")

    def known():
        return {i["photo_id"] for i in boss.get("/engineer-photos").json()["items"]}

    assert known() == set()
    first, second = str(uuid.uuid4()), str(uuid.uuid4())
    for photo in (first, first, second):
        assert put(asha, f"/mobile/profile/photo/{photo}").status_code == 204
    assert known() == {second}
    assert get(asha, "/mobile/configuration").json()["photo_id"] == second
    assert get(asha, f"/mobile/photos/{first}").status_code == 404
    assert get(asha, f"/mobile/photos/{second}").status_code == 200
    assert len(files()) == 2
    for _ in range(2):
        assert delete(asha, "/mobile/profile/photo").status_code == 204
    assert known() == set()
    assert get(asha, "/mobile/configuration").json()["photo_id"] is None
    assert files() == []


def test_managers_see_profile_pictures_of_their_regions_only(client, phones):
    for phone in phones.values():
        assert put(phone, f"/mobile/profile/photo/{uuid.uuid4()}").status_code == 204
    people = {
        e["display_name"]: e["engineer_id"]
        for e in Portal(client, "boss").get("/me").json()["engineers"]
    }
    manager = Portal(client, "mira")
    assert manager.get(f"/engineers/{people['Asha']}/photo").status_code == 200
    assert manager.get(f"/engineers/{people['Ravi']}/photo").status_code == 404
    shown = manager.get("/engineer-photos").json()["items"]
    assert [i["engineer_id"] for i in shown] == [people["Asha"]]
    ravis = Portal(client, "boss").get("/engineer-photos").json()["items"]
    ravis = next(i["photo_id"] for i in ravis if i["engineer_id"] == people["Ravi"])
    assert get(phones["asha"], f"/mobile/photos/{ravis}").status_code == 404


# Files


def test_hidden_data_is_removed_and_the_photo_is_upright(phones):
    exif = Image.Exif()
    exif[0x0112] = 6  # taken with the phone on its side
    exif[0x010F] = "SecretPhone"
    exif.get_ifd(0x8825)[2] = (18.0, 31.0, 12.0)  # where it was taken
    asha = phones["asha"]
    trip = drive(asha, MORNING)
    photo = add(asha, trip, picture(exif=exif, comment=b"SecretComment"))
    content = get(asha, f"/mobile/photos/{photo}").content
    stored = Image.open(io.BytesIO(content))
    assert stored.size == (800, 1200)
    assert not stored.getexif()
    assert b"Secret" not in content


@pytest.mark.parametrize("kind", ["PNG", "WEBP"])
def test_png_and_webp_are_accepted(phones, kind):
    trip = drive(phones["asha"], MORNING)
    add(phones["asha"], trip, picture(kind))


@pytest.mark.parametrize(
    "content",
    [b"", b"<svg onload=alert(1)>", b"%PDF-1.7", picture("GIF"), picture()[:200]],
    ids=["empty", "svg", "pdf", "gif", "cut off"],
)
def test_other_files_are_refused_whatever_they_claim_to_be(phones, content):
    asha = phones["asha"]
    trip = drive(asha, MORNING)
    path = f"/mobile/trips/{trip}/photos/{uuid.uuid4()}"
    reply = put(asha, path, content, **{"Content-Type": "image/jpeg"})
    assert (reply.status_code, reply.json()["error"]["code"]) == (415, "UNSUPPORTED_PHOTO")
    assert ids(asha, trip) == []
    assert files() == []


def test_too_large_photos_are_refused(phones, monkeypatch):
    asha = phones["asha"]
    trip = drive(asha, MORNING)
    path = f"/mobile/trips/{trip}/photos/{uuid.uuid4()}"
    assert put(asha, path, b"x" * (10 * 1024 * 1024 + 1)).status_code == 413
    monkeypatch.setattr(photos, "MAX_PIXELS", 1000)
    assert put(asha, path).json()["error"]["code"] == "PHOTO_TOO_LARGE"
    # The larger limit is for photos only.
    record = point(MORNING + timedelta(minutes=1), note="x" * 1_000_001)
    assert asha.batch("/locations/batch", [record], trip).status_code == 413
