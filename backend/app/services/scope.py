"""Which engineers a portal user may see. Every portal query is limited by `engineers`."""

import uuid

from sqlalchemy import Select, select

from app.models import Engineer, ManagerRegion, Region, User
from app.security import is_admin


def _with_subregions(top: Select) -> Select:
    # Unnamed: one query can hold two of these, the manager's own regions and the chosen one.
    tree = top.cte(recursive=True)
    tree = tree.union(select(Region.region_id).where(Region.parent_region_id == tree.c.region_id))
    return select(tree.c.region_id)


def regions(user: User) -> Select:
    if is_admin(user):
        return select(Region.region_id)
    return _with_subregions(
        select(ManagerRegion.region_id).where(ManagerRegion.user_id == user.user_id)
    )


def engineers(
    user: User, engineer_id: uuid.UUID | None = None, region_id: uuid.UUID | None = None
) -> Select:
    """IDs of the engineers the user may see, narrowed by the filters chosen on screen."""
    query = select(Engineer.engineer_id)
    if not is_admin(user):
        query = query.where(Engineer.region_id.in_(regions(user)))
    if engineer_id:
        query = query.where(Engineer.engineer_id == engineer_id)
    if region_id:
        chosen = select(Region.region_id).where(Region.region_id == region_id)
        query = query.where(Engineer.region_id.in_(_with_subregions(chosen)))
    return query
