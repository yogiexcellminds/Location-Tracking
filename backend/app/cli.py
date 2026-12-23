"""Create accounts: python -m app.cli create-user --help"""

import argparse
import getpass
import os

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.db import get_engine
from app.models import Engineer, Region, Role, User
from app.security import hash_password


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
            region = None
            if args.region:
                region = db.scalar(select(Region).where(Region.region_code == args.region))
                if region is None:
                    region = Region(region_code=args.region, region_name=args.region)
                    db.add(region)
                    db.flush()
            user.engineer = Engineer(
                employee_code=args.employee_code,
                engineer_type=args.type,
                region_id=region.region_id if region else None,
            )
        db.add(user)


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
    user.add_argument("--region", help="region code; created if it does not exist")
    args = parser.parse_args()
    if args.role == "ENGINEER" and not args.employee_code:
        parser.error("--employee-code is required for engineers")
    password = os.environ.get("NEW_PASSWORD") or getpass.getpass("Password: ")
    if len(password) < 10:
        parser.error("password must have at least 10 characters")
    create_user(args, password)
    print(f"Created {args.role} {args.username}")


if __name__ == "__main__":
    main()
