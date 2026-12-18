"""Copy Supabase Storage objects to content-addressed local files."""
import hashlib
import json
import os
from pathlib import Path
import re
import sys
import tempfile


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
                digest = hashlib.sha256()
                size = 0
                temporary = None
                try:
                    with tempfile.NamedTemporaryFile(dir=blobs, delete=False) as output:
                        temporary = Path(output.name)
                        for chunk in body.iter_chunks(chunk_size=1024 * 1024):
                            output.write(chunk)
                            digest.update(chunk)
                            size += len(chunk)
                    if size != response["ContentLength"] or size != item["Size"]:
                        raise RuntimeError("Object size changed during backup")
                    checksum = digest.hexdigest()
                    temporary.replace(blobs / checksum)
                    temporary = None
                finally:
                    body.close()
                    if temporary is not None:
                        temporary.unlink(missing_ok=True)
                records.append({
                    "bucket": name, "key": key, "sha256": checksum, "size": size,
                    "content_type": response.get("ContentType"),
                    "cache_control": response.get("CacheControl"),
                    "metadata": response.get("Metadata", {}),
                })
    manifest = {"version": 1, "buckets": [b["Name"] for b in buckets], "objects": records}
    (root / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")


def storage_settings(environ):
    names = ("TIMELESS_STORAGE_REGION", "TIMELESS_STORAGE_ACCESS_KEY_ID",
             "TIMELESS_STORAGE_SECRET_ACCESS_KEY")
    if any(not environ.get(name, "").strip() for name in names):
        raise ValueError("Missing Storage configuration")
    return tuple(environ[name] for name in names)


def main():
    import boto3
    from botocore.config import Config
    region, access_key, secret_key = storage_settings(os.environ)
    ref = "mwfmuzctogvzdttatfbh"
    endpoint = "https://" + ref + ".storage.supabase.co/storage/v1/s3"
    client = boto3.client(
        "s3", endpoint_url=endpoint, region_name=region,
        aws_access_key_id=access_key,
        aws_secret_access_key=secret_key,
        config=Config(s3={"addressing_style": "path"}, retries={"max_attempts": 4}),
    )
    copy_storage(client, sys.argv[1])


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        # Only emit bounded diagnostic fields, never messages, URLs or keys.
        kind = type(error).__name__
        kind = kind if re.fullmatch(r"[A-Za-z][A-Za-z0-9_]{0,63}", kind) else "UnknownError"
        response = getattr(error, "response", {})
        status = response.get("ResponseMetadata", {}).get("HTTPStatusCode") if isinstance(response, dict) else None
        status = status if isinstance(status, int) and 100 <= status <= 599 else "unknown"
        errno = getattr(error, "errno", None)
        print(f"Storage backup failed: type={kind} http={status} errno={errno if isinstance(errno, int) else 'unknown'}",
              file=sys.stderr)
        sys.exit(1)
