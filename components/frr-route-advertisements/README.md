# frr-route-advertisements

Enables the FRR-K8s daemon (`additionalRoutingCapabilities.providers: [FRR]`)
and OVN-Kubernetes route advertisements on the cluster Network operator. This
is a **cluster-wide networking change**: it rolls out FRR-K8s on every node.
Apply it on lab clusters only, and review "About BGP routing" and "About route
advertisements" in the OpenShift advanced networking documentation first.

Disable by removing the fields (see "Disabling BGP routing" in the docs).
