"""Architecture diagrams for the digital banking platform.

    pip install diagrams reportlab   (graphviz must be installed)
    python3 architecture.py          -> ../architecture-diagram.pdf

Diagrams-as-code so the picture is reviewed and versioned like everything else.
"""
from diagrams import Cluster, Diagram, Edge
from diagrams.azure.compute import KubernetesServices, VM, ContainerRegistries
from diagrams.azure.network import ApplicationGateway, LoadBalancers, VirtualNetworkGateways
from diagrams.azure.security import KeyVaults
from diagrams.azure.storage import BlobStorage
from diagrams.generic.network import Firewall, Router
from diagrams.generic.storage import Storage
from diagrams.k8s.compute import Pod
from diagrams.k8s.controlplane import APIServer
from diagrams.onprem.ci import GitlabCI
from diagrams.onprem.client import Users
from diagrams.onprem.database import Postgresql
from diagrams.onprem.gitops import Argocd
from diagrams.onprem.logging import Loki
from diagrams.onprem.monitoring import Grafana, Prometheus
from diagrams.onprem.network import Haproxy, Internet, Nginx
from diagrams.onprem.registry import Harbor
from diagrams.onprem.security import Vault
from diagrams.onprem.compute import Server
from diagrams.onprem.iac import Ansible, Terraform
from diagrams.onprem.vcs import Gitlab
from diagrams.generic.os import Ubuntu

GRAPH = {
    "fontsize": "22",
    "fontname": "Helvetica-Bold",
    "pad": "0.4",
    "nodesep": "0.45",
    "ranksep": "0.9",
    "splines": "spline",
    "dpi": "170",
}
NODE = {"fontsize": "11", "fontname": "Helvetica"}
EDGE = {"fontsize": "10", "fontname": "Helvetica"}


def zone(label, color, bg):
    return {"label": label, "style": "rounded,filled", "fillcolor": bg, "pencolor": color,
            "penwidth": "2", "fontname": "Helvetica-Bold", "fontsize": "14", "labeljust": "l"}


def sub(label):
    return {"label": label, "style": "rounded,dashed", "bgcolor": "white", "pencolor": "#8a94a6",
            "fontname": "Helvetica", "fontsize": "12", "labeljust": "l"}


def overall():
    with Diagram("Digital Banking Platform - Hybrid Architecture (primary DC1 on-prem + Azure warm-standby DR)",
                 filename="page1-architecture", outformat="png", show=False, direction="LR",
                 graph_attr=GRAPH, node_attr=NODE, edge_attr=EDGE):
        customers = Users("Customers\n(web / mobile)")

        with Cluster("Internet edge", graph_attr=zone("Internet edge", "#b42318", "#fef3f2")):
            gslb = Internet("Global DNS / GSLB\nhealth-checked failover\nDC1 <-> Azure")
            ddos = Router("ISP DDoS scrubbing\n(volumetric)")

        with Cluster("DC1 - on-prem VMware vSphere", graph_attr=zone("DC1 - on-prem (VMware vSphere, 3 racks)", "#175cd3", "#f5f8ff")):
            pfw = Firewall("Perimeter FW\n(HA pair)")

            with Cluster("DMZ  VLAN 110  10.10.10.0/24", graph_attr=sub("DMZ  VLAN 110  10.10.10.0/24")):
                waf = Firewall("F5 BIG-IP LTM+ASM\nWAF, bot defence,\ngeo-blocking, TLS")
                with Cluster("SPA static tier (keepalived VIP)", graph_attr=sub("SPA static tier - NGINX x2, keepalived VIP")):
                    spa = [Nginx("web-01"), Nginx("web-02")]

            ifw = Firewall("Internal FW\n(zone segmentation)")

            with Cluster("APP  VLAN 120  10.10.20.0/23 - Kubernetes (kubeadm 1.36)",
                         graph_attr=sub("APP  VLAN 120 - Kubernetes (kubeadm 1.36, Calico, PSA restricted)")):
                tor = Router("ToR switches\nBGP + BFD\n(ECMP)")
                with Cluster("Control plane x3 (stacked etcd, kube-vip API VIP)", graph_attr=sub("Control plane x3 - stacked etcd, kube-vip VIP")):
                    cp = APIServer("kube-apiserver\naudit + encryption\nOIDC")
                with Cluster("system pool x3", graph_attr=sub("system pool x3 (tainted)")):
                    ingress = Nginx("NGINX Ingress\n(MetalLB BGP VIP)\ncache + rate limit")
                    argocd = Argocd("Argo CD +\nRollouts")
                    prom = Prometheus("Prometheus /\nAlertmanager")
                    kyv = Server("Kyverno, ESO,\ncert-manager, Velero")
                with Cluster("node group A - accounts x3", graph_attr=sub("node group A - accounts x3")):
                    acc = Pod("accounts-service\nHPA 3-12, PDB")
                with Cluster("node group B - payments x3", graph_attr=sub("node group B - payments x3")):
                    pay = Pod("payments-service\nHPA 3-12, PDB")

            with Cluster("DATA  VLAN 130  10.10.30.0/24", graph_attr=sub("DATA  VLAN 130  10.10.30.0/24")):
                pglb = Haproxy("HAProxy x2 + VIP\n:5000 RW  :5001 RO")
                with Cluster("Patroni cluster (etcd DCS)", graph_attr=sub("Patroni x3 - sync replication, 1 per rack")):
                    pg = [Postgresql("pg-01"), Postgresql("pg-02"), Postgresql("pg-03")]
                obj = Storage("S3 object store\npgBackRest repo1\nLoki, Velero")

            with Cluster("SECURITY / MGMT  VLAN 140", graph_attr=sub("SECURITY / MGMT  VLAN 140 + shared services")):
                vault = Vault("Vault x3 (Raft)\nKV, DB creds,\nPKI, Transit")
                gitlab = Gitlab("GitLab + runners")
                harbor = Harbor("Harbor\n(Trivy, cosign,\nproxy cache)")
                siem = Server("SIEM\n(audit logs)")

        with Cluster("Azure DR region", graph_attr=zone("Azure DR region - warm standby (private, no public endpoints)", "#027a48", "#ecfdf3")):
            vpn = VirtualNetworkGateways("VPN GW / ExpressRoute\n(IPsec, BGP)")
            appgw = ApplicationGateway("App Gateway WAF_v2\n(enabled at DR)")
            aks = KubernetesServices("Private AKS\nsame charts via Argo CD\npools at min size")
            pgdr_lb = LoadBalancers("ILB -> Patroni\n/primary probe")
            pgdr = VM("Patroni standby x3\n(streaming from DC1)")
            acr = ContainerRegistries("ACR\n(Harbor replica)")
            kv = KeyVaults("Key Vault HSM\nVault auto-unseal")
            blob = BlobStorage("Immutable Blob\npgBackRest repo2,\nVault snapshots")

        # north-south
        customers >> Edge(color="#b42318", penwidth="2") >> gslb >> ddos >> pfw >> waf
        waf >> Edge(label="static") >> spa[0]
        waf >> Edge(label="/api") >> ifw >> tor >> Edge(label="VIP") >> ingress
        ingress >> acc
        ingress >> pay
        pay >> Edge(style="dashed", label="balance check") >> acc
        acc >> Edge(label="TLS verify-full") >> pglb
        pay >> pglb
        pglb >> pg[0]
        pg[0] >> Edge(style="dashed", label="sync") >> pg[1]
        pg[0] >> Edge(style="dashed") >> pg[2]
        pg[1] >> Edge(style="dotted", label="WAL archive") >> obj

        # control / supply chain
        gitlab >> Edge(color="#6941c6", label="signed images") >> harbor
        argocd << Edge(color="#6941c6", label="pull (GitOps)") << gitlab
        vault >> Edge(color="#c4320a", style="dashed", label="dynamic DB creds") >> kyv
        prom >> Edge(style="dotted", color="#667085") >> siem

        # DR replication
        pg[0] >> Edge(color="#027a48", penwidth="2", label="async streaming\nRPO <= 5 min") >> vpn >> pgdr_lb >> pgdr
        harbor >> Edge(color="#027a48", style="dashed", label="replication") >> acr
        obj >> Edge(color="#027a48", style="dashed", label="repo2") >> blob
        vault >> Edge(color="#027a48", style="dashed", label="unseal / snapshots") >> kv
        gslb >> Edge(color="#027a48", style="dashed", label="on DR declaration") >> appgw >> aks
        aks >> pgdr_lb


def cicd():
    with Diagram("CI/CD, supply chain and GitOps release flow",
                 filename="page2-cicd", outformat="png", show=False, direction="LR",
                 graph_attr=GRAPH, node_attr=NODE, edge_attr=EDGE):
        dev = Users("Engineers\n(MR + review)")
        with Cluster("GitLab CI (on-prem, k8s runners, no cluster creds)",
                     graph_attr=zone("GitLab CI - on-prem k8s runners, no cluster credentials", "#6941c6", "#f9f5ff")):
            val = GitlabCI("validate\nlint, gitleaks,\ntrivy config, kubeconform,\nkyverno test")
            test = GitlabCI("test\nunit + race, semgrep,\ngovulncheck")
            build = GitlabCI("build\nrootless BuildKit\nprovenance")
            scan = GitlabCI("scan\nTrivy HIGH/CRIT gate\nSBOM (SPDX)")
            sign = Vault("sign\ncosign via Vault\nTransit (key never\nleaves Vault)")
            promote = GitlabCI("promote prod\nMR pins digest\n2 approvals + CAB")
        harbor = Harbor("Harbor\nimmutable release tags")
        repo = Gitlab("GitOps repo\ngitops/apps/*/values-<env>.yaml")
        with Cluster("Clusters (pull-based)", graph_attr=zone("Clusters - pull-based delivery", "#175cd3", "#f5f8ff")):
            iu = Argocd("Argo CD Image Updater\n(dev: newest main-sha,\nstaging: newest semver)")
            argo = Argocd("Argo CD\nsync + self-heal")
            kyv = Server("Kyverno admission\nverify signature +\nSBOM attestation")
            ro = Pod("Argo Rollouts canary\n25% -> 50% -> 100%\nPrometheus analysis,\nauto-rollback")
            prom = Prometheus("Prometheus\nerror rate, p99")
        dev >> val >> test >> build >> scan >> sign >> harbor
        harbor >> Edge(label="new tag") >> iu >> Edge(label="git write-back") >> repo
        promote >> Edge(label="MR (prod)") >> repo
        repo >> argo >> kyv >> ro
        ro << Edge(style="dashed", label="analysis") << prom


def network():
    with Diagram("Network zones and allowed flows (default deny between zones)",
                 filename="page3-network", outformat="png", show=False, direction="TB",
                 graph_attr=dict(GRAPH, ranksep="0.7"), node_attr=NODE, edge_attr=EDGE):
        inet = Internet("Internet")
        with Cluster("DMZ", graph_attr=zone("DMZ - VLAN 110 - 10.10.10.0/24", "#b42318", "#fef3f2")):
            waf = Firewall("WAF / F5")
            web = Nginx("SPA web x2")
        with Cluster("APP", graph_attr=zone("APP - VLAN 120 - 10.10.20.0/23 (+ MetalLB 10.10.22.0/27)", "#175cd3", "#f5f8ff")):
            k8s = Ubuntu("Kubernetes nodes\n(Calico default-deny\nper namespace)")
        with Cluster("DATA", graph_attr=zone("DATA - VLAN 130 - 10.10.30.0/24", "#b54708", "#fffaeb")):
            lb = Haproxy("HAProxy VIP")
            db = Postgresql("Patroni x3")
        with Cluster("SEC / MGMT", graph_attr=zone("SECURITY / MGMT - VLAN 140 - 10.10.40.0/24", "#6941c6", "#f9f5ff")):
            vault = Vault("Vault x3")
            mgmt = Ansible("Bastion / CI runners\n(Ansible, Terraform)")
        with Cluster("Azure DR", graph_attr=zone("Azure DR - 10.50.0.0/16 (IPsec / ExpressRoute)", "#027a48", "#ecfdf3")):
            dr = VM("Patroni standby / AKS")

        inet >> Edge(label="443") >> waf
        waf >> Edge(label="443") >> web
        waf >> Edge(label="443 -> ingress VIP") >> k8s
        k8s >> Edge(label="5000/5001") >> lb >> Edge(label="5432 / 8008") >> db
        k8s >> Edge(label="8200 (ESO)") >> vault
        vault >> Edge(label="5432 (DB engine)") >> lb
        db >> Edge(label="5432 replication", color="#027a48") >> dr
        mgmt >> Edge(label="22 (SSH cert)", style="dashed") >> k8s
        mgmt >> Edge(label="22", style="dashed") >> db
        mgmt >> Edge(label="22 / 8200", style="dashed") >> vault
        mgmt >> Edge(label="22", style="dashed") >> web


if __name__ == "__main__":
    overall()
    cicd()
    network()
