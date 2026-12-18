"""Copy Supabase Storage objects to content-addressed local files."""
import hashlib
import json
import os
from pathlib import Path
import sys


def copy_storage(client, destination):
    root = Path(destination)
    blobs = root / "blobs"
    blobs.mkdir(parents=True, exist_ok=True)
    records = []
    buckets = client.list_buckets()["Buckets"]
    for bucket in buckets:
        name = bucket["Name"]
        for page in client.get_paginator("list_objects_v2").paginate(Bucket=name):
            for item in page.get("Contents", []):
                key = item["Key"]
                response = client.get_object(Bucket=name, Key=key)
                body = response["Body"]
                temporary = blobs / "download.tmp"
                digest = hashlib.sha256()
                size = 0
                try:
                    with temporary.open("wb") as output:
                        for chunk in body.iter_chunks(chunk_size=1024 * 1024):
                            output.write(chunk)
                            digest.update(chunk)
                            size += len(chunk)
                finally:
                    body.close()
                if size != response["ContentLength"] or size != item["Size"]:
                    temporary.unlink(missing_ok=True)
                    raise RuntimeError("Object size changed during backup")
                checksum = digest.hexdigest()
                temporary.replace(blobs / checksum)
                records.append({
                    "bucket": name, "key": key, "sha256": checksum, "size": size,
                    "content_type": response.get("ContentType"),
                    "cache_control": response.get("CacheControl"),
                    "metadata": response.get("Metadata", {}),
                })
    manifest = {"version": 1, "buckets": [b["Name"] for b in buckets], "objects": records}
    (root / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")


def main():
    import boto3
    from botocore.config import Config
    ref = "mwfmuzctogvzdttatfbh"
    endpoint = "https://" + ref + ".storage.supabase.co/storage/v1/s3"
    client = boto3.client(
        "s3", endpoint_url=endpoint, region_name=os.environ["STORAGE_REGION"],
        aws_access_key_id=os.environ["STORAGE_ACCESS_KEY_ID"],
        aws_secret_access_key=os.environ["STORAGE_SECRET_ACCESS_KEY"],
        config=Config(s3={"addressing_style": "path"}, retries={"max_attempts": 4}),
    )
    copy_storage(client, sys.argv[1])


if __name__ == "__main__":
    try:
        main()
    except Exception:
        sys.exit("Storage backup failed; check credentials and connectivity securely.")
