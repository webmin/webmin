use WebminCore;
init_config();

# Webmin Users calls these with the selected user's effective module ACL.
sub acl_security_form {
    my ($access) = @_;
    for my $cap (qw(datasets partitions destroy_table install_tools)) {
        print ui_table_row($text{"disk_acl_$cap"}, ui_yesno_radio($cap,$access->{$cap}));
    }
}

sub acl_security_save {
    my ($access,$form) = @_;
    for my $cap (qw(datasets partitions destroy_table install_tools)) {
        $access->{$cap} = ($form->{$cap} // '') eq '1' ? 1 : 0;
    }
}
1;
