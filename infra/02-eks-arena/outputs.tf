output "cluster_name" {
  description = "Ephemeral Amazon EKS cluster name."
  value       = aws_eks_cluster.arena.name
}

output "cluster_endpoint" {
  description = "EKS Kubernetes API endpoint."
  value       = aws_eks_cluster.arena.endpoint
}

output "cluster_certificate_authority_data" {
  description = "Base64-encoded cluster CA certificate."
  value       = aws_eks_cluster.arena.certificate_authority[0].data
}

output "vpc_id" {
  description = "EKS arena VPC ID."
  value       = aws_vpc.arena.id
}

output "node_group_name" {
  description = "Managed node group name."
  value       = aws_eks_node_group.arena.node_group_name
}
