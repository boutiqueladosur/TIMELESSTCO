"""H10.3 barrier concurrency and durable tombstone prototype, disposable CI only.
Reuses the local-only connection checks and three-connection lock harness.
No Storage API or actual cleanup state transitions.
"""
import sys
import uuid
from h10_2_concurrency import connection, one, check, race, setup
import psycopg


def new_key(conn):
    p, _ = setup(conn)
    path = f"products/{p}/{uuid.uuid4()}.jpg"
    with conn.transaction():
        conn.execute("insert into private.media_keys(storage_path,product_id) values(%s,%s)", (path,p))
        conn.execute("insert into storage.objects(bucket_id,name) values('catalog-media',%s)", (path,))
    return p,path


def link(conn,p,path):
    return one(conn,"insert into public.product_images(product_id,storage_path) values(%s,%s) returning id",(p,path))


def retire(conn,path):
    return one(conn,"select gate,gate_version from private.h103_retire(%s,null)",(path,))


def run():
    with connection() as a, connection() as b, connection() as c:
        p,path=new_key(c)
        _,result=race(a,b,c,lambda x:link(x,p,path),lambda x:retire(x,path))
        check(result[0]=="PZ012","B01 retirement must lose to committed link")
        check(one(c,"select gate from private.media_keys where storage_path=%s",(path,))[0]=="OPEN","B01 gate changed")
        check(one(c,"select count(*) from public.product_images where storage_path=%s",(path,))[0]==1,"B01 reference lost")
        print("B01 CONCURRENT_LINK_FIRST PASS")
        p,path=new_key(c)
        _,result=race(a,b,c,lambda x:retire(x,path),lambda x:link(x,p,path))
        check(result[0]=="PZ012","B02 late link accepted")
        check(one(c,"select gate from private.media_keys where storage_path=%s",(path,))[0]=="CLOSED","B02 closed gate lost")
        check(one(c,"select count(*) from public.product_images where storage_path=%s",(path,))[0]==0,"B02 reference created")
        print("B02 CONCURRENT_RETIRE_FIRST PASS")
        p,path=new_key(c)
        _,result=race(a,b,c,lambda x:retire(x,path),lambda x:link(x,p,path),rollback=True)
        check(result[0]=="ok","B03 rollback failed to restore open gate")
        check(one(c,"select gate from private.media_keys where storage_path=%s",(path,))[0]=="OPEN","B03 rollback closed key")
        print("B03 CONCURRENT_ROLLBACK PASS")


def after_restart():
    with connection() as c:
        rows=c.execute("select product_id,storage_path from private.media_keys where gate='CLOSED' order by storage_path").fetchall()
        check(len(rows)>0,"B12 no closed key fixture")
        for p,path in rows:
            try:
                link(c,p,path)
            except psycopg.Error as e:
                check(e.sqlstate=="PZ012","B12 unexpected rejection code")
            else:
                raise AssertionError("B12 closed gate reopened after restart")
        print("B12 RESTART_TOMBSTONE PASS (prototype only)")


if __name__=="__main__":
    if sys.argv[1:]==["--after-restart"]:
        after_restart()
    elif not sys.argv[1:]:
        run()
    else:
        raise SystemExit("Unknown arguments")
