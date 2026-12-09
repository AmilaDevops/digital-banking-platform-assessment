"""Assemble the rendered diagrams into docs/architecture-diagram.pdf (A3 landscape)."""
from reportlab.lib import colors
from reportlab.lib.pagesizes import A3, landscape
from reportlab.lib.styles import getSampleStyleSheet
from reportlab.lib.units import mm
from reportlab.platypus import Image, PageBreak, Paragraph, SimpleDocTemplate, Spacer, Table, TableStyle
from PIL import Image as PILImage

PAGE = landscape(A3)
W, H = PAGE
M = 12 * mm
styles = getSampleStyleSheet()
small = styles["BodyText"].clone("small", fontSize=9, leading=12)


def fit(path, max_w, max_h):
    w, h = PILImage.open(path).size
    s = min(max_w / w, max_h / h)
    return Image(path, w * s, h * s)


def notes(lines):
    return Paragraph("<br/>".join(lines), small)


story = []
story.append(fit("page1-architecture.png", W - 2 * M, H - 2 * M - 40 * mm))
story.append(Spacer(1, 4 * mm))
story.append(notes([
    "<b>Reading the diagram.</b> Red = customer traffic path. Green = DR replication / failover path. Purple = software supply chain. "
    "Dashed boxes are VLAN security zones; every arrow between zones crosses the internal firewall pair and is listed on page 3.",
    "<b>Availability.</b> Every tier is N+1 across three racks (vSphere DRS host groups + Kubernetes topology spread): F5 pair, SPA x2, 3 control plane, "
    "3 ingress, >=3 replicas per service on dedicated pools, HAProxy x2, Patroni x3 (synchronous standby), Vault x3. "
    "<b>DR:</b> async replication to Azure, RPO <= 5 min, RTO <= 1 h (manual, declared failover via GSLB).",
]))
story.append(PageBreak())
story.append(fit("page2-cicd.png", W - 2 * M, H - 2 * M - 40 * mm))
story.append(Spacer(1, 4 * mm))
story.append(notes([
    "<b>Promotion model.</b> dev: every merge to main (main-&lt;sha&gt;) is rolled out automatically by Image Updater. "
    "staging: every release tag &lt;service&gt;/vX.Y.Z. prod: a merge request that pins the digest tested in staging, two code-owner approvals and a change ticket; "
    "Argo Rollouts canary with Prometheus analysis aborts and rolls back on its own.",
    "<b>Trust chain.</b> Only images signed with the CI key (Vault Transit, non-exportable) and carrying an SBOM attestation are admitted (Kyverno verifyImages). "
    "CI has no Kubernetes credentials at all.",
]))
story.append(PageBreak())
story.append(fit("page3-network.png", W * 0.50, H - 2 * M - 10 * mm))

rows = [
    ["#", "Source", "Destination", "Port", "Purpose"],
    ["1", "Internet", "F5 VIP (DMZ)", "443/tcp", "Customer HTTPS (WAF, geo-blocking, bot defence)"],
    ["2", "F5 self-IPs 10.10.10.0/28", "SPA web VIP 10.10.10.10", "443/tcp", "Static SPA (re-encrypted)"],
    ["3", "F5 self-IPs", "Ingress VIP 10.10.22.10 (BGP)", "443/tcp", "API traffic to NGINX Ingress"],
    ["4", "K8s nodes 10.10.20.0/23", "HAProxy VIP 10.10.30.10", "5000-5001/tcp", "Postgres RW / RO"],
    ["5", "HAProxy 10.10.30.21-22", "Patroni 10.10.30.11-13", "5432, 8008/tcp", "DB traffic + health checks"],
    ["6", "K8s nodes", "Vault VIP 10.10.40.10", "8200/tcp", "ESO / cert-manager"],
    ["7", "Vault 10.10.40.0/24", "HAProxy VIP", "5000/tcp", "DB secrets engine (create/revoke users)"],
    ["8", "Patroni primary", "Azure standby 10.50.1.0/24", "5432/tcp", "Streaming replication over IPsec"],
    ["9", "Bastion / CI 10.0.40.0/24", "All zones", "22/tcp", "Ansible (Vault-signed SSH certs, 30 min)"],
    ["10", "Prometheus (APP)", "All VMs", "9100, 9187, 8404, 8200", "Metrics"],
    ["11", "All VMs + K8s", "SIEM collector", "6514/tcp", "Syslog over TLS (audit)"],
    ["12", "ToR switches", "System nodes", "179/tcp, 3784/udp", "BGP + BFD (MetalLB)"],
    ["-", "anything else", "", "", "DENY + log (zone firewall and host nftables)"],
]
cell = small.clone("cell", fontSize=7.5, leading=9)
rows = [rows[0]] + [[Paragraph(str(c), cell) for c in r] for r in rows[1:]]
t = Table(rows, colWidths=[9 * mm, 40 * mm, 42 * mm, 28 * mm, 56 * mm], hAlign="LEFT")
t.setStyle(TableStyle([
    ("FONT", (0, 0), (-1, -1), "Helvetica", 8),
    ("FONT", (0, 0), (-1, 0), "Helvetica-Bold", 8),
    ("BACKGROUND", (0, 0), (-1, 0), colors.HexColor("#1d2939")),
    ("TEXTCOLOR", (0, 0), (-1, 0), colors.white),
    ("ROWBACKGROUNDS", (0, 1), (-1, -1), [colors.white, colors.HexColor("#f2f4f7")]),
    ("GRID", (0, 0), (-1, -1), 0.25, colors.HexColor("#d0d5dd")),
    ("VALIGN", (0, 0), (-1, -1), "MIDDLE"),
]))
img = story.pop()
story.append(Table([[img, [Paragraph("<b>Inter-zone flow matrix (prod)</b>", styles["Heading3"]), t,
                          Spacer(1, 4 * mm),
                          notes(["Inside the cluster, every app namespace starts from default-deny NetworkPolicy; the chart opens only "
                                 "ingress-controller -> app, Prometheus -> app, app -> DNS, app -> Postgres VIP and declared east-west calls "
                                 "(payments -> accounts). Full matrix: docs/network-firewall-matrix.md."])]]],
                   colWidths=[W * 0.52, W * 0.48 - 2 * M], style=[("VALIGN", (0, 0), (-1, -1), "TOP")]))


def footer(c, d):
    c.setFont("Helvetica", 8)
    c.setFillColor(colors.HexColor("#667085"))
    c.drawString(M, 6 * mm, "Digital Banking Platform - DevOps technical assessment - architecture")
    c.drawRightString(W - M, 6 * mm, f"page {d.page}")


SimpleDocTemplate("../architecture-diagram.pdf", pagesize=PAGE, leftMargin=M, rightMargin=M, topMargin=M, bottomMargin=M,
                  title="Digital Banking Platform - Architecture", author="Platform team").build(story, onFirstPage=footer, onLaterPages=footer)
print("wrote ../architecture-diagram.pdf")
