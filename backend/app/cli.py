"""Create accounts: python -m app.cli create-user --help"""

import argparse
import getpass
import os

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.db import get_engine
from app.demo import load_demo_data
from app.models import Engineer, ManagerRegion, Region, Role, User
from app.security import hash_password


def find_or_create_region(db: Session, code: str) -> Region:
    region = db.scalar(select(Region).where(Region.region_code == code))
    if region is None:
        region = Region(region_code=code, region_name=code)
        db.add(region)
        db.flush()
    return region


def create_user(args: argparse.Namespace, password: str) -> None:
    with Session(get_engine()) as db, db.begin():
        role = db.scalars(select(Role).where(Role.role_code == args.role)).one()
        user = User(
            username=args.username,
            display_name=args.name,
            password_hash=hash_password(password),
            roles=[role],
        )
        if args.role == "ENGINEER":
            region = find_or_create_region(db, args.region[0]) if args.region else None
            user.engineer = Engineer(
                employee_code=args.employee_code,
                engineer_type=args.type,
                region_id=region.region_id if region else None,
            )
        db.add(user)
        if args.role == "MANAGER":
            db.flush()
            for code in dict.fromkeys(args.region):
                region = find_or_create_region(db, code)
                db.add(ManagerRegion(user_id=user.user_id, region_id=region.region_id))


def main() -> None:
    parser = argparse.ArgumentParser(prog="python -m app.cli")
    commands = parser.add_subparsers(required=True)
    user = commands.add_parser(
        "create-user", help="password is prompted, or read from NEW_PASSWORD"
    )
    user.add_argument("--username", required=True)
    user.add_argument("--name", required=True)
    user.add_argument("--role", choices=["ENGINEER", "MANAGER", "ADMIN"], required=True)
    user.add_argument("--employee-code", help="required for engineers")
    user.add_argument("--type", choices=["SALES", "SERVICE"], default="SERVICE")
    user.add_argument(
        "--region",
        action="append",
        default=[],
        help="region code, created if it does not exist; repeat it for a manager of several",
    )
    user.set_defaults(demo=False)
    demo = commands.add_parser("load-demo-data", help="fill an empty database with sample trips")
    demo.set_defaults(demo=True)
    args = parser.parse_args()
    if args.demo:
        load_demo_data()
        return
    if args.role == "MANAGER" and not args.region:
        parser.error("--region is required for managers: it decides which engineers they see")
    if args.role == "ENGINEER" and len(args.region) > 1:
        parser.error("an engineer belongs to one region")
    if args.role == "ENGINEER" and not args.employee_code:
        parser.error("--employee-code is required for engineers")
    password = os.environ.get("NEW_PASSWORD") or getpass.getpass("Password: ")
    if len(password) < 10:
        parser.error("password must have at least 10 characters")
    create_user(args, password)
    print(f"Created {args.role} {args.username}")


if __name__ == "__main__":
    main()
