variable "hosts" {
    default = ["host1", "host2", "host3"]
}
resource "null_resource" "hosts" {
    count = "${length(var.hosts)}"
    provisioner "local-exec" {
        command = "echo ${var.hosts[count.index]} > tmp_${count.index}.txt"
    }
}