import http.server,os,re,sys,time,threading
R=sys.argv[1]; conn=0; peak=0; L=threading.Lock()
T={'.mp4':'video/mp4','.m4a':'audio/mp4','.html':'text/html; charset=utf-8','.m3u8':'application/vnd.apple.mpegurl','.ts':'video/mp2t'}
class H(http.server.BaseHTTPRequestHandler):
    protocol_version='HTTP/1.1'
    def log_message(s,*a): pass
    def do_HEAD(s): s.do_GET()
    def do_GET(s):
        global conn,peak
        p=s.path.split('?')[0]
        if p=='/peak':
            b=str(peak).encode(); peak=0; s.send_response(200); s.send_header('Content-Length',str(len(b))); s.end_headers(); s.wfile.write(b); return
        name='big.zip' if p=='/private.zip' else p.lstrip('/')
        f=os.path.join(R,name)
        odd=p[1:].split('.')[0] if p.endswith('.bin') and p!='/empty.bin' else ''
        if odd=='redir': s.send_response(302); s.send_header('Location','http://localhost:8099/big.zip'); s.send_header('Content-Length','0'); s.end_headers(); return
        if odd: name='big.zip'; f=os.path.join(R,name)
        ok=os.path.isfile(f) and '..' not in p
        if p=='/private.zip' and 'sid=secret42' not in (s.headers.get('Cookie') or ''): ok=None
        if not ok:
            s.send_response(403 if ok is None else 404); s.send_header('Content-Length','0'); s.end_headers(); return
        d=open(f,'rb').read(); rng=s.headers.get('Range')
        if odd=='refuse' and rng: s.send_response(416); s.send_header('Content-Length','0'); s.end_headers(); return
        if odd=='few' and conn>=3: s.send_response(503); s.send_header('Content-Length','0'); s.end_headers(); return
        if odd in('noranges','nolength'): s.headers.replace_header('Range','') if rng else None
        a,b=0,len(d)-1; m=re.match(r'bytes=(\d+)-(\d*)',s.headers.get('Range') or '')
        if m: a=int(m[1]); b=min(b,int(m[2])) if m[2] else b
        s.send_response(206 if m else 200)
        if m: s.send_header('Content-Range',f'bytes {a}-{b}/{len(d)}')
        if name.endswith('.html'): s.send_header('Set-Cookie','sid=secret42')
        s.send_header('Accept-Ranges','bytes'); s.send_header('ETag','"%s"'%name); s.send_header('Content-Type',T.get(os.path.splitext(name)[1],'application/octet-stream')); (s.send_header('Connection','close') if odd=='nolength' else s.send_header('Content-Length',str(b-a+1))); s.end_headers()
        if s.command=='HEAD': return
        with L: conn+=1; peak=max(peak,conn)
        try:
            for i in range(a,b+1,65536):
                if odd=='drop' and i-a>=1<<20: s.close_connection=True; s.connection.close(); return
                s.wfile.write(d[i:min(i+65536,b+1)])
                if name=='slow.iso': time.sleep(.5)
            if odd=='nolength': s.close_connection=True
        except OSError: s.close_connection=True
        finally:
            with L: conn-=1
class S(http.server.ThreadingHTTPServer): request_queue_size=128; daemon_threads=True
S(('127.0.0.1',8099),H).serve_forever()
