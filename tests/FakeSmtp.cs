using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Threading;

namespace ElrTest
{
    /// <summary>A minimal SMTP server for the tests: EHLO, STARTTLS or implicit TLS, AUTH LOGIN / PLAIN, MAIL, RCPT, DATA, QUIT.</summary>
    public sealed class FakeSmtp : IDisposable
    {
        readonly TcpListener _listener = new TcpListener(IPAddress.Loopback, 0);
        readonly Thread _thread;
        public int Port;
        public X509Certificate2 Certificate;
        public bool OfferStartTls, ImplicitTls, OfferLogin = true, OfferPlain = true;
        public string User, Password, RefuseRecipient;
        public string AuthUser, AuthPassword, Mechanism, From;
        public bool UsedTls;
        public List<string> Commands = new List<string>(), Recipients = new List<string>(), Messages = new List<string>();

        public FakeSmtp()
        {
            _listener.Start();
            Port = ((IPEndPoint)_listener.LocalEndpoint).Port;
            _thread = new Thread(Loop) { IsBackground = true };
            _thread.Start();
        }

        void Loop()
        {
            while (true)
            {
                TcpClient client;
                try { client = _listener.AcceptTcpClient(); } catch { return; }
                try { using (client) Serve(client.GetStream()); } catch { }
            }
        }

        Stream _s;
        string Line()
        {
            var b = new List<byte>();
            while (true) { int x = _s.ReadByte(); if (x < 0) return null; if (x == '\n') break; if (x != '\r') b.Add((byte)x); }
            return Encoding.ASCII.GetString(b.ToArray());
        }
        void Send(string l) { var b = Encoding.ASCII.GetBytes(l + "\r\n"); _s.Write(b, 0, b.Length); _s.Flush(); }
        bool _tls;
        void Secure() { var ssl = new SslStream(_s, false); ssl.AuthenticateAsServer(Certificate, false, false); _s = ssl; UsedTls = true; _tls = true; }

        void Serve(Stream stream)
        {
            _s = stream;
            _tls = false;
            if (ImplicitTls) Secure();
            Send("220 fake.test ESMTP ready");
            while (true)
            {
                string l = Line();
                if (l == null) return;
                lock (Commands) Commands.Add(l.StartsWith("AUTH PLAIN ") ? "AUTH PLAIN ***" : l);
                string u = l.ToUpperInvariant();
                if (u.StartsWith("EHLO"))
                {
                    Send("250-fake.test Hello");
                    Send("250-SIZE 10000000");
                    if (OfferStartTls && !_tls) Send("250-STARTTLS");
                    var auth = new List<string>();
                    if (OfferLogin) auth.Add("LOGIN");
                    if (OfferPlain) auth.Add("PLAIN");
                    if (auth.Count > 0) Send("250-AUTH " + string.Join(" ", auth));
                    Send("250 8BITMIME");
                }
                else if (u == "STARTTLS") { Send("220 2.0.0 ready for TLS"); Secure(); }
                else if (u == "AUTH LOGIN")
                {
                    Mechanism = "LOGIN";
                    Send("334 VXNlcm5hbWU6"); AuthUser = Encoding.UTF8.GetString(Convert.FromBase64String(Line()));
                    Send("334 UGFzc3dvcmQ6"); AuthPassword = Encoding.UTF8.GetString(Convert.FromBase64String(Line()));
                    Send(AuthUser == User && AuthPassword == Password ? "235 2.7.0 Authentication successful" : "535 5.7.3 Authentication unsuccessful");
                }
                else if (u.StartsWith("AUTH PLAIN "))
                {
                    Mechanism = "PLAIN";
                    var parts = Encoding.UTF8.GetString(Convert.FromBase64String(l.Substring(11))).Split('\0');
                    AuthUser = parts[1]; AuthPassword = parts[2];
                    Send(AuthUser == User && AuthPassword == Password ? "235 2.7.0 Authentication successful" : "535 5.7.3 Authentication unsuccessful");
                }
                else if (u.StartsWith("MAIL FROM:")) { From = l.Substring(10); Send("250 2.1.0 Sender OK"); }
                else if (u.StartsWith("RCPT TO:"))
                {
                    string r = l.Substring(8).Trim('<', '>', ' ');
                    if (RefuseRecipient != null && r == RefuseRecipient) Send("550 5.1.10 RESOLVER.ADR.RecipientNotFound; Recipient not found");
                    else { Recipients.Add(r); Send("250 2.1.5 Recipient OK"); }
                }
                else if (u == "DATA")
                {
                    Send("354 Start mail input; end with <CRLF>.<CRLF>");
                    var sb = new StringBuilder();
                    string d;
                    while ((d = Line()) != null && d != ".") sb.Append(d.StartsWith("..") ? d.Substring(1) : d).Append("\r\n");
                    lock (Messages) Messages.Add(sb.ToString());
                    Send("250 2.6.0 <fake-1@fake.test> [InternalId=1] Queued mail for delivery");
                }
                else if (u == "QUIT") { Send("221 2.0.0 Bye"); return; }
                else Send("500 5.3.3 Unrecognized command");
            }
        }

        public void Dispose() { try { _listener.Stop(); } catch { } }

        /// <summary>Self-signed certificate of the server (exportable key, as SslStream needs on Windows).</summary>
        public static X509Certificate2 NewCertificate(string name)
        {
            using (var rsa = System.Security.Cryptography.RSA.Create(2048))
            {
                var req = new System.Security.Cryptography.X509Certificates.CertificateRequest("CN=" + name, rsa, System.Security.Cryptography.HashAlgorithmName.SHA256, System.Security.Cryptography.RSASignaturePadding.Pkcs1);
                var san = new SubjectAlternativeNameBuilder(); san.AddDnsName(name); req.CertificateExtensions.Add(san.Build());
                using (var c = req.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(30)))
                    return new X509Certificate2(c.Export(X509ContentType.Pfx, "t"), "t", X509KeyStorageFlags.Exportable);
            }
        }
    }
}
