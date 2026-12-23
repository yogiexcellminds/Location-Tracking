from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from app.db import get_db
from app.models import AuditLog, User
from app.security import require_admin
from app.services import policy
from app.services.policy import TrackingPolicy

router = APIRouter(prefix="/admin", tags=["admin"])


@router.get("/tracking-policy")
def get_policy(
    user: User = Depends(require_admin), db: Session = Depends(get_db)
) -> TrackingPolicy:
    return policy.load(db)


@router.put("/tracking-policy")
def put_policy(
    body: TrackingPolicy, user: User = Depends(require_admin), db: Session = Depends(get_db)
) -> TrackingPolicy:
    before = policy.load(db)
    policy.save(db, body, user)
    db.add(
        AuditLog(
            actor_user_id=user.user_id,
            action="TRACKING_POLICY_CHANGED",
            entity_type="app_configuration",
            entity_id=policy.KEY,
            details={"before": before.model_dump(), "after": body.model_dump()},
        )
    )
    return body
