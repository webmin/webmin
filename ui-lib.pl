use vars qw($theme_no_table $ui_radio_selector_donejs $module_name
	    $ui_multi_select_donejs, $ui_formcount,
	    $ui_form_end_side_by_side_donecss,
	    $ui_form_grouped_buttons_donecss);

=head1 ui-lib.pl

Common functions for generating HTML for Webmin user interface elements.
Some example code :

 use WebminCore;
 init_config();
 ui_print_header(undef, 'My Module', '');

 print ui_form_start('save.cgi');
 print ui_table_start('My form', undef, 2);

 print ui_table_row('Enter your name',
	ui_textbox('name', undef, 40));

 print ui_table_end();
 print ui_form_end([ [ undef, 'Save' ] ]);

 ui_print_footer('/', 'Webmin index');

=cut

####################### utility functions

=head2 ui_link(href, text, [class], [tags])

Returns HTML for an <a href>.

=item href - Link

=item text - Text to display for link

=item class - Optional additional CSS classes to include

=item tags - Additional HTML attributes for the <a> tag.

=cut

sub ui_link
{
return &theme_ui_link(@_) if (defined(&theme_ui_link));
my ($href, $text, $class, $tags) = @_;
return ("<a class='ui_link".($class ? " ".$class : "")."' href='$href'".($tags ? " ".$tags : "").">$text</a>");
}

=head2 ui_help(title)

Returns HTML for help tooltip bubble

=item title - help tooltip title

=cut

sub ui_help
{
return &theme_ui_help(@_) if (defined(&theme_ui_help));
my ($title) = @_;
$title = &html_escape(&html_strip($title));
return ("<sup class=\"ui_help\" aria-label=\"$title\" data-tooltip><samp>?</samp></sup>");
}

=head2 ui_img(src, alt, title, [class], [tags])

Returns HTML for an <img src>.

=item src - Image path and filename

=item alt - Alt text for screen readers, etc.

=item title - Element title, and tooltip when user hovers over image

=item class - Optional additional CSS classes to include

=item tags - Additional HTML attributes for the <img> tag

=cut

sub ui_img
{
my ($src, $alt, $title, $class, $tags) = @_;
$src = &module_icon_url($src);
return &theme_ui_img($src, @_[1..$#_]) if (defined(&theme_ui_img));
my $esrc   = &quote_escape($src);
my $ealt   = &quote_escape($alt);
my $etitle = &quote_escape($title);
return ("<img src='".$esrc."' class='ui_img".($class ? " ".$class : "")."' alt='$ealt' ".($title ne '' ? "title='$etitle'" : "").($tags ? " ".$tags : "").">");
}

=head2 ui_gap(width, [height], [class])

Returns HTML for an invisible box of the given size. It holds the place of
something that is not shown, such as a missing move arrow, so that whatever
is next to it stays in line.

=item width - Width in pixels.

=item height - Height in pixels, defaulting to the width.

=item class - Extra CSS class names for the box.

=cut
sub ui_gap
{
return &theme_ui_gap(@_) if (defined(&theme_ui_gap));
my ($width, $height, $class) = @_;
$width = int($width);
$height = defined($height) && $height ne '' ? int($height) : $width;
my $classes = "ui_gap";
$classes .= " ".$class if ($class);
return "<span class='".&quote_escape($classes)."' ".
       "style='display: inline-block; vertical-align: middle; ".
       "width: ${width}px; height: ${height}px;'></span>";
}

=head2 ui_link_button(href, text, [target], [tags])

Returns HTML for a button, which opens a URL when clicked. The parameters are :

=item href - Link URL

=item text - Text to display on the button

=item target - Window name to open the link in

=item tags - Additional HTML attributes for the <input> tag.

=cut

sub ui_link_button
{
return &theme_ui_link_button(@_) if (defined(&theme_ui_link_button));
my ($href, $label, $target, $tags) = @_;
$target ||= "_self";
return &ui_button($label, undef, 0,
	"onClick='window.open(\"".&quote_javascript($href)."\", \"$target\")' ".
	$tags);
}

####################### table generation functions

# tag_class(tags, class)
# Adds a class to a string of tag attributes, merging it into an existing
# class attribute so that a tag never gets two of them
sub tag_class
{
return &theme_tag_class(@_) if (defined(&theme_tag_class));
my ($tags, $class) = @_;
return "class='$class'" if (!$tags);
return $tags if ($tags =~ s/class=(['"])([^'"]*)\1/class=$1$2 $class$1/);
return "$tags class='$class'";
}

=head2 ui_table_start(heading, [tabletags], [cols], [&default-tds], [right-heading])

Returns HTML for the start of a form block into which labelled inputs can
be placed. By default this is implemented as a table with another table inside
it, but themes may override this with their own layout.

The parameters are :

=item heading - Text to show at the top of the form.

=item tabletags - HTML attributes to put in the outer <table>, typically something like width=100%.

=item cols - Desired number of columns for labels and fields. Defaults to 4, but can be 2 for forms with lots of wide inputs.

=item default-tds - An optional array reference of HTML attributes for the <td> tags in each row of the table.

=item right-heading - HTML to appear in the heading, aligned to the right.

=cut
sub ui_table_start
{
return &theme_ui_table_start(@_) if (defined(&theme_ui_table_start));
my ($heading, $tabletags, $cols, $tds, $rightheading) = @_;
# Expose the column count so CSS can size the form layout.
my $formcols = $cols || 4;
if (defined($main::ui_table_cols)) {
	# Push on stack, for nested call
	push(@main::ui_table_cols_stack, $main::ui_table_cols);
	push(@main::ui_table_pos_stack, $main::ui_table_pos);
	push(@main::ui_table_default_tds_stack, $main::ui_table_default_tds);
	}
my $rv;
my $colspan = 1;

if (!$main::WRAPPER_OPEN) {
	# A class in the table tags, such as the login form's, joins the
	# wrapper class instead of being lost as a second class attribute
	$rv .= "<table ".&tag_class($tabletags, 'shrinkwrapper').">\n";
	$rv .= "<tr><td>\n";
	}
$main::WRAPPER_OPEN++;
$rv .= "<table class='ui_table' $tabletags>\n";
if (defined($heading) || defined($rightheading)) {
	# Heading row, with an optional part at the right
	$rv .= "<thead><tr>";
	# Add the main heading when present.
	if (defined($heading)) {
		$rv .= "<td><b>$heading</b></td>"
		}
	# Put optional actions or context at the right.
	if (defined($rightheading)) {
		$rv .= "<td align=right>$rightheading</td>";
		$colspan++;
		}
	$rv .= "</tr></thead>\n";
	}
$rv .= "<tbody> <tr class='ui_table_body'> <td colspan=$colspan>".
       "<table class='ui_form_rows ui_form_rows_$formcols' width=100%>\n";
$main::ui_table_cols = $formcols;
$main::ui_table_pos = 0;
$main::ui_table_default_tds = $tds;
return $rv;
}

=head2 ui_table_end

Returns HTML for the end of a block started by ui_table_start.

=cut
sub ui_table_end
{
return &theme_ui_table_end(@_) if (defined(&theme_ui_table_end));
my $rv;
if ($main::ui_table_cols == 4 && $main::ui_table_pos) {
	# Add an empty block to balance the table
	$rv .= &ui_table_row(" ", " ");
	}
if (@main::ui_table_cols_stack) {
	# Back to the column state of the enclosing table
	$main::ui_table_cols = pop(@main::ui_table_cols_stack);
	$main::ui_table_pos = pop(@main::ui_table_pos_stack);
	$main::ui_table_default_tds = pop(@main::ui_table_default_tds_stack);
	}
else {
	# No enclosing table
	$main::ui_table_cols = undef;
	$main::ui_table_pos = undef;
	$main::ui_table_default_tds = undef;
	}
$rv .= "</tbody></table></td></tr></table>\n";
if ($main::WRAPPER_OPEN==1) {
	# Close the card around the outermost table
	$rv .= "</td></tr>\n";
	$rv .= "</table>\n";
	}
$main::WRAPPER_OPEN--;
return $rv;
}

=head2 ui_table_row(label, value, [cols], [&td-tags], [&tr-tags])

Returns HTML for a row in a table started by ui_table_start, with a 1-column
label and 1+ column value. The parameters are :

=item label - Label for the input field. If this is undef, no label is displayed.

=item value - HTML for the input part of the row.

=item cols - Number of columns the value should take up, defaulting to 1.

=item td-tags - Array reference of HTML attributes for the <td> tags in this row.

=item tr-tags - Array reference of HTML attributes and class names for the <tr> tag.

=cut
sub ui_table_row
{
return &theme_ui_table_row(@_) if (defined(&theme_ui_table_row));
my ($label, $value, $cols, $tds, $trs) = @_;
$cols ||= 1;
$tds ||= $main::ui_table_default_tds;
my $rv;
if ($main::ui_table_pos+$cols+1 > $main::ui_table_cols &&
    $main::ui_table_pos != 0) {
	# If the requested number of cols won't fit in the number
	# remaining, start a new row
	my $leftover = $main::ui_table_cols - $main::ui_table_pos;
	$rv .= "<td colspan=$leftover></td>\n";
	$rv .= "</tr>\n";
	$main::ui_table_pos = 0;
	}
if (defined($label) &&
    ($value =~ /id="([^"]+)"/ || $value =~ /id='([^']+)'/ ||
     $value =~ /id=([^>\s]+)/)) {
	# Value contains an input with an ID
	my $id = $1;
	$label = "<label for=\"".&quote_escape($id)."\">$label</label>";
	}
my $trtags_attrs = ref($trs) eq 'ARRAY' && $trs->[0] ? " $trs->[0]" : "";
my $trtags_class = ref($trs) eq 'ARRAY' && $trs->[1] ? " $trs->[1]" : "";
$rv .= "<tr class='ui_form_pair$trtags_class'$trtags_attrs>\n" if ($main::ui_table_pos%$main::ui_table_cols == 0);
$rv .= "<td class='ui_form_label' $tds->[0]><b>$label</b></td>\n" if (defined($label));
$rv .= "<td class='ui_form_value' colspan=$cols $tds->[1]>$value</td>\n";
$main::ui_table_pos += $cols+(defined($label) ? 1 : 0);
if ($main::ui_table_pos%$main::ui_table_cols == 0) {
	$rv .= "</tr>\n";
	$main::ui_table_pos = 0;
	}
return $rv;
}

=head2 ui_table_hr

Returns HTML for a row in a block started by ui_table_row, with a horizontal
line inside it to separate sections.

=cut
sub ui_table_hr
{
return &theme_ui_table_hr(@_) if (defined(&theme_ui_table_hr));
my $rv;
if ($main::ui_table_pos) {
	$rv .= "</tr>\n";
	$main::ui_table_pos = 0;
	}
$rv .= "<tr class='ui_form_pair'>\n";
$rv .= "<td class='ui_form_label' colspan=$main::ui_table_cols><hr></td>\n";
$rv .= "</tr>\n";
return $rv;
}

=head2 ui_table_span(text)

Outputs a table row that spans the whole table, and contains the given text.

=cut
sub ui_table_span
{
my ($text) = @_;
return &theme_ui_table_span(@_) if (defined(&theme_ui_table_span));
my $rv;
if ($ui_table_pos) {
	$rv .= "</tr>\n";
	$ui_table_pos = 0;
	}
$rv .= "<tr class='ui_table_span'> ".
       "<td colspan='$main::ui_table_cols'>$text</td> </tr>\n";
return $rv;
}

=head2 ui_columns_start(&headings, [width-percent], [noborder], [&tdtags], [heading], [sortable], [class])

Returns HTML for the start of a multi-column table, with the given headings.
The parameters are :

=item headings - An array reference of headers for the table's columns.

=item width-percent - Desired width as a percentage, or undef to let the browser decide.

=item noborder - Set to 1 if the table should not have a border.

=item tdtags - An optional reference to an array of HTML attributes for the table's <td> tags.

=item heading - An optional heading to put above the table.

=item sortable - Set to 1 to ask the theme for client-side sorting and searching of this table, such as with DataTables in the Authentic theme. The table is marked with a data-sortable attribute. A module can instead request this for all tables on its pages with sortable=1 in module.info.

=item class - Extra CSS class names for the table, such as a theme's no-hover for a table whose rows are inputs.

=cut
sub ui_columns_start
{
return &theme_ui_columns_start(@_) if (defined(&theme_ui_columns_start));
my ($heads, $width, $noborder, $tdtags, $title, $sortable, $class) = @_;
my ($href) = grep { $_ =~ /<a\s+href/i } @$heads;
my $rv;
$ui_columns_row_toggle = 0;
# A theme that supplies only the closing tags expects one table to close.
if (!defined(&theme_ui_columns_end)) {
	push(@main::columns_bordered, !$noborder);
	if (!$noborder && !$main::COLUMNS_WRAPPER_OPEN) {
		# Nested bordered tables share the outer scroll container.
		$rv .= "<table class='wrapper' width=".($width || 100)."%>\n";
		$rv .= "<tr><td><div class='ui_columns_scroll'>\n";
		}
	$main::COLUMNS_WRAPPER_OPEN++ if (!$noborder);
	}
# Tables are sorted by sorttable.js unless their headings are links, or
# always when the caller asked for a sortable table
my @classes;
push(@classes, "ui_table") if (!$noborder);
push(@classes, "sortable") if (!$href || $sortable);
push(@classes, "ui_columns");
push(@classes, $class) if ($class);
$rv .= "<table".(@classes ? " class='".join(" ", @classes)."'" : "").
    (defined($width) ? " width=$width%" : "").
    ($sortable ? " data-sortable='1'" : "").">\n";
if ($title) {
	# Title row spanning the table, above the column headings
	$rv .= "<thead> <tr ".&tag_class($tb, 'ui_columns_heading').">".
	       "<td colspan=".scalar(@$heads)."><b>$title</b></td>".
	       "</tr> </thead> <tbody>\n";
	}
$rv .= "<thead> <tr ".&tag_class($tb, 'ui_columns_heads').">\n";
my $i;
for($i=0; $i<@$heads; $i++) {
	$rv .= "<td ".$tdtags->[$i]."><b>".
	       ($heads->[$i] eq "" ? "<br>" : $heads->[$i])."</b></td>\n";
	}
$rv .= "</tr></thead> <tbody>\n";
return $rv;
}

=head2 ui_columns_row(&columns, &tdtags)

Returns HTML for a row in a multi-column table. The parameters are :

=item columns - Reference to an array containing the HTML to show in the columns for this row.

=item tdtags - An optional array reference containing HTML attributes for the row's <td> tags.

=cut
sub ui_columns_row
{
return &theme_ui_columns_row(@_) if (defined(&theme_ui_columns_row));
$ui_columns_row_toggle = $ui_columns_row_toggle ? '0' : '1';
my ($cols, $tdtags) = @_;
my $rv;
$rv .= "<tr class='ui_columns_row row$ui_columns_row_toggle'>\n";
my $i;
for($i=0; $i<@$cols; $i++) {
	$rv .= "<td ".$tdtags->[$i].">".
	       ($cols->[$i] !~ /\S/ ? "<br>" : $cols->[$i])."</td>\n";
	}
$rv .= "</tr>\n";
return $rv;
}

=head2 ui_columns_header(&columns, &tdtags)

Returns HTML for a row in a multi-column table, styled as a header. Parameters
are the same as ui_columns_row.

=cut
sub ui_columns_header
{
return &theme_ui_columns_header(@_) if (defined(&theme_ui_columns_header));
my ($cols, $tdtags) = @_;
my $rv;
$rv .= "<tr ".&tag_class($tb, 'ui_columns_header').">\n";
for(my $i=0; $i<@$cols; $i++) {
	$rv .= "<td ".$tdtags->[$i]."><b>".
	       ($cols->[$i] eq "" ? "<br>" : $cols->[$i])."</b></td>\n";
	}
$rv .= "</tr>\n";
return $rv;
}

=head2 ui_checked_columns_row(&columns, &tdtags, checkname, checkvalue, [checked?], [disabled], [tags])

Returns HTML for a row in a multi-column table, in which the first column
contains a checkbox. The parameters are :

=item columns - Reference to an array containing the HTML to show in the columns for this row.

=item tdtags - An optional array reference containing HTML attributes for the row's <td> tags.

=item checkname - Name for the checkbox input. Should be the same for all rows.

=item checkvalue - Value for this checkbox input.

=item checked - Set to 1 if it should be checked by default.

=item disabled - Set to 1 if the checkbox should be disabled and thus un-clickable.

=item tags - Extra HTML tags to include in the radio button.

=cut
sub ui_checked_columns_row
{
return &theme_ui_checked_columns_row(@_) if (defined(&theme_ui_checked_columns_row));
$ui_columns_row_toggle = $ui_columns_row_toggle ? '0' : '1';
my ($cols, $tdtags, $checkname, $checkvalue, $checked, $disabled, $tags) = @_;
my $rv;
my $rid = &quote_escape("row_${checkname}_${checkvalue}");
my $mycb = &tag_class($cb,
	"row$ui_columns_row_toggle ui_checked_columns");
$rv .= "<tr id=\"$rid\" $mycb>\n";
$rv .= "<td class='ui_checked_checkbox' ".$tdtags->[0].">".
       &ui_checkbox($checkname, $checkvalue, undef, $checked, $tags,
		    $disabled).
       "</td>\n";
my $i;
for($i=0; $i<@$cols; $i++) {
	$rv .= "<td ".$tdtags->[$i+1].">";
	if ($cols->[$i] !~ /<a\s+href|<input|<select|<textarea/) {
		# Plain cells become labels for the control, so a click on
		# them selects it
		$rv .= "<label for=\"".
			&quote_escape("${checkname}_${checkvalue}")."\">";
		}
	$rv .= ($cols->[$i] !~ /\S/ ? "<br>" : $cols->[$i]);
	if ($cols->[$i] !~ /<a\s+href|<input|<select|<textarea/) {
		# Close that label
		$rv .= "</label>";
		}
	$rv .= "</td>\n";
	}
$rv .= "</tr>\n";
return $rv;
}

=head2 ui_radio_columns_row(&columns, &tdtags, checkname, checkvalue, [checked], [disabled], [tags])

Returns HTML for a row in a multi-column table, in which the first
column is a radio button. The parameters are :

=item columns - Reference to an array containing the HTML to show in the columns for this row.

=item tdtags - An optional array reference containing HTML attributes for the row's <td> tags.

=item checkname - Name for the radio button input. Should be the same for all rows.

=item checkvalue - Value for this radio button option.

=item checked - Set to 1 if it should be checked by default.

=item disabled - Set to 1 if the radio button should be disabled and thus un-clickable.

=item tags - Extra HTML tags to include in the radio button.

=cut
sub ui_radio_columns_row
{
return &theme_ui_radio_columns_row(@_) if (defined(&theme_ui_radio_columns_row));
my ($cols, $tdtags, $checkname, $checkvalue, $checked, $disabled, $tags) = @_;
my $rv;
my $rid = &quote_escape("row_${checkname}_${checkvalue}");
my $mycb = &tag_class($cb, "ui_radio_columns");
$rv .= "<tr $mycb id=\"$rid\">\n";
$rv .= "<td ".$tdtags->[0]." class='ui_radio_radio'>".
       &ui_oneradio($checkname, $checkvalue, undef, $checked, $tags, $disabled).
       "</td>\n";
my $i;
for($i=0; $i<@$cols; $i++) {
	$rv .= "<td ".$tdtags->[$i+1].">";
	if ($cols->[$i] !~ /<a\s+href|<input|<select|<textarea/) {
		# Plain cells become labels for the control, so a click on
		# them selects it
		$rv .= "<label for=\"".
			&quote_escape("${checkname}_${checkvalue}")."\">";
		}
	$rv .= ($cols->[$i] !~ /\S/ ? "<br>" : $cols->[$i]);
	if ($cols->[$i] !~ /<a\s+href|<input|<select|<textarea/) {
		# Close that label
		$rv .= "</label>";
		}
	$rv .= "</td>\n";
	}
$rv .= "</tr>\n";
return $rv;
}

=head2 ui_columns_end

Returns HTML to end a table started by ui_columns_start.

=cut
sub ui_columns_end
{
return &theme_ui_columns_end(@_) if (defined(&theme_ui_columns_end));
# A theme that only supplies the opener expects the original closing tag.
return "</table>\n" if (defined(&theme_ui_columns_start));
my $rv = "</tbody> </table>\n";
# Borderless tables share any surrounding wrapper and never close it.
return $rv if (!pop(@main::columns_bordered));
# Close the shared scroll container with the outermost table.
if ($main::COLUMNS_WRAPPER_OPEN == 1) {
	$rv .= "</div></td> </tr> </table>\n";
	}
$main::COLUMNS_WRAPPER_OPEN--;
return $rv;
}

=head2 ui_columns_table(&headings, width-percent, &data, &types, no-sort, title, empty-msg, [sortable])

Returns HTML for a complete table, typically generated internally by
ui_columns_start, ui_columns_row and ui_columns_end. The parameters are :

=item headings - An array ref of heading HTML.

=item width-percent - Preferred total width

=item data - A 2x2 array ref of table contents. Each can either be a simple string, or a hash ref like :

  { 'type' => 'group', 'desc' => 'Some section title' }
  { 'type' => 'string', 'value' => 'Foo', 'colums' => 3,
    'nowrap' => 1 }
  { 'type' => 'checkbox', 'name' => 'd', 'value' => 'foo',
    'label' => 'Yes', 'checked' => 1, 'disabled' => 1 }
  { 'type' => 'radio', 'name' => 'd', 'value' => 'foo', ... }

=item types - An array ref of data types, such as 'string', 'number', 'bytes' or 'date'

=item no-sort - Set to 1 to disable sorting by theme.

=item title - Text to appear above the table.

=item empty-msg - Message to display if no data.

=item sortable - Set to 1 to ask the theme for client-side sorting and searching, as for ui_columns_start.

=cut
sub ui_columns_table
{
return &theme_ui_columns_table(@_) if (defined(&theme_ui_columns_table));
my ($heads, $width, $data, $types, $nosort, $title, $emptymsg,
    $sortable) = @_;
my $rv;

# Just show empty message if no data
if ($emptymsg && !@$data) {
	$rv .= &ui_subheading($title) if ($title);
	$rv .= "<span class='ui_emptymsg'><b>$emptymsg</b></span><p>\n";
	return $rv;
	}

# Are there any checkboxes in each column? If so, make those columns narrow.
# Themes that draw their own rows style cells by the top alignment tag.
my @tds = map { "valign='top'" } @$heads;
my $maxwidth = 0;
foreach my $r (@$data) {
	my $cc = 0;
	foreach my $c (@$r) {
		if (ref($c) &&
		    ($c->{'type'} eq 'checkbox' || $c->{'type'} eq 'radio')) {
			$tds[$cc] .= " width=5" if ($tds[$cc] !~ /width=/);
			}
		$cc++;
		}
	$maxwidth = $cc if ($cc > $maxwidth);
	}
$rv .= &ui_columns_start($heads, $width, 0, \@tds, $title, $sortable);

# Add the data rows
foreach my $r (@$data) {
	my $c0;
	if (ref($r->[0]) && ($r->[0]->{'type'} eq 'checkbox' ||
			     $r->[0]->{'type'} eq 'radio')) {
		# First column is special
		$c0 = $r->[0];
		$r = [ @$r[1..(@$r-1)] ];
		}
	# Turn data into HTML
	my @rtds = @tds;
	my @cols;
	my $cn = 0;
	$cn++ if ($c0);
	foreach my $c (@$r) {
		if (!ref($c)) {
			# Plain old string
			push(@cols, $c);
			}
		elsif ($c->{'type'} eq 'checkbox') {
			# Checkbox in non-first column
			push(@cols, &ui_checkbox($c->{'name'}, $c->{'value'},
					         $c->{'label'}, $c->{'checked'},
						 $c->{'tags'},
						 $c->{'disabled'}));
			}
		elsif ($c->{'type'} eq 'radio') {
			# Radio button in non-first column
			push(@cols, &ui_oneradio($c->{'name'}, $c->{'value'},
					         $c->{'label'}, $c->{'checked'},
						 $c->{'tags'},
						 $c->{'disabled'}));
			}
		elsif ($c->{'type'} eq 'group') {
			# Header row that spans whole table
			$rv .= &ui_columns_header([ $c->{'desc'} ],
						  [ "colspan=$width" ]);
			next;
			}
		elsif ($c->{'type'} eq 'string') {
			# A string, which might be special
			push(@cols, $c->{'value'});
			if ($c->{'columns'} > 1) {
				splice(@rtds, $cn, $c->{'columns'},
				       "colspan=".$c->{'columns'});
				}
			if ($c->{'nowrap'}) {
				$rtds[$cn] .= " nowrap";
				}
			$rtds[$cn] .= " ".$c->{'td'} if ($c->{'td'});
			}
		$cn++;
		}
	# Add the row
	if (!$c0) {
		$rv .= &ui_columns_row(\@cols, \@rtds);
		}
	elsif ($c0->{'type'} eq 'checkbox') {
		$rv .= &ui_checked_columns_row(\@cols, \@rtds, $c0->{'name'},
					       $c0->{'value'}, $c0->{'checked'},
					       $c0->{'disabled'},
					       $c0->{'tags'});
		}
	elsif ($c0->{'type'} eq 'radio') {
		$rv .= &ui_radio_columns_row(\@cols, \@rtds, $c0->{'name'},
					     $c0->{'value'}, $c0->{'checked'},
					     $c0->{'disabled'},
					     $c0->{'tags'});
		}
	}

$rv .= &ui_columns_end();
return $rv;
}

=head2 ui_form_columns_table(cgi, &buttons, select-all, &otherlinks, &hiddens, &headings, width-percent, &data, &types, no-sort, title, empty-msg, form-no, [sortable])

Similar to ui_columns_table, but wrapped in a form. Parameters are :

=item cgi - URL to submit the form to.

=item buttons - An array ref of buttons at the end of the form, similar to that taken by ui_form_end.

=item select-all - If set to 1, include select all / invert links.

=item otherslinks - An array ref of other links to put at the top of the table, each of which is a 3-element hash ref of url, text and alignment (left or right).

=item hiddens - An array ref of hidden fields, each of which is a 2-element array ref containing the name and value.

=item formno - Index of this form on the page. Defaults to 0, but should be set if there is more than one form on the page.

=item sortable - If set to 1, the table is marked for client-side sorting and searching by themes that support it, as for ui_columns_table.

All other parameters are the same as ui_columns_table.

=cut
sub ui_form_columns_table
{
return &theme_ui_form_columns_table(@_)
	if (defined(&theme_ui_form_columns_table));
my ($cgi, $buttons, $selectall, $others, $hiddens,
       $heads, $width, $data, $types, $nosort, $title, $emptymsg, $formno,
       $sortable) = @_;
my $rv;

# Build links
my @leftlinks = map { "<a href='$_->[0]'>$_->[1]</a>" }
		       grep { $_->[2] ne 'right' } @$others;
my @rightlinks = map { "<a href='$_->[0]'>$_->[1]</a>" }
		       grep { $_->[2] eq 'right' } @$others;
my $links;

# Add select links
if (@$data) {
	if ($selectall) {
		my $cbname;
		foreach my $r (@$data) {
			foreach my $c (@$r) {
				if (ref($c) && $c->{'type'} eq 'checkbox') {
					$cbname = $c->{'name'};
					last;
					}
				}
			}
		if ($cbname) {
			unshift(@leftlinks, &select_all_link($cbname, $formno),
				    &select_invert_link($cbname, $formno));
			}
		}
	}

# Turn to HTML
if (@rightlinks) {
	$links = &ui_grid_table([ &ui_links_row(\@leftlinks),
				  &ui_links_row(\@rightlinks) ], 2, 100,
			        [ undef, "align='right'" ]);
	}
elsif (@leftlinks) {
	$links = &ui_links_row(\@leftlinks);
	}

# Start the form, if we need one
if (@$data) {
	$rv .= &ui_form_start($cgi, "post");
	foreach my $h (@$hiddens) {
		$rv .= &ui_hidden(@$h);
		}
	$rv .= $links;
	}

# Add the table
$rv .= &ui_columns_table($heads, $width, $data, $types, $nosort, $title,
			 $emptymsg, $sortable);

# Add the bottom links unless excluded
if ($selectall != 2) {
	$rv .= $links;
	}

# Add form end
if (@$data) {
	$rv .= &ui_form_end($buttons);
	}

return $rv;
}

####################### form generation functions

=head2 ui_form_elements_wrapper(formdata, formid, [class], [tags])

HTML5 allows to have form elements to be placed outside of an actual
form to provide support for nested forms. The requirement is to have
`id` attribute set on the form and `form` attribute to be set on each
element referencing the given form. This is the wrapper for such form
elements.

=cut
sub ui_form_elements_wrapper
{
return &theme_ui_form_elements_wrapper(@_) if (defined(&theme_ui_form_elements_wrapper));
my ($formdata, $formid, $class, $tags) = @_;
return "<div class='ui_form_elements_wrapper".
           ($class ? " $class" : "")."'".
           ($tags ? " ".$tags : "").">$formdata</div>"
}

=head2 ui_form_start(script, method, [target], [tags])

Returns HTML for the start of a a form that submits to some script. The
parameters are :

=item script - CGI script to submit to, like save.cgi.

=item method - HTTP method, which must be one of 'get', 'post' or 'form-data'. If form-data is used, the target CGI must call ReadParseMime to parse parameters.

=item target - Optional target window or frame for the form.

=item tags - Additional HTML attributes for the form tag.

=cut
sub ui_form_start
{
$ui_formcount ||= 0;
return &theme_ui_form_start(@_) if (defined(&theme_ui_form_start));
my ($script, $method, $target, $tags) = @_;
my $rv;
$rv .= "<form class='ui_form' action='".&html_escape($script)."' ".
	($method eq "post" ? "method='post'" :
	 $method eq "form-data" ?
		"method='post' enctype='multipart/form-data'" :
		"method='get'").
	($target ? " target='$target'" : "").
        ($tags ? " ".$tags : "").">\n";
return $rv;
}

=head2 ui_form_end([&buttons], [width], [nojs])

Returns HTML for the end of a form, optionally with a row of submit buttons.
These are specified by the buttons parameter, which is an array reference
of array refs, with the following elements :

=item HTML value for the submit input for the button, or undef for none.

=item Text to appear on the button.

=item HTML or other inputs to appear after the button.

=item Set to 1 if the button should be disabled.

=item Additional HTML attributes to appear inside the button's input tag.

=item Don't include generated javascript for ui_opt_textbox

=cut
sub ui_form_end
{
$ui_formcount++;
return &theme_ui_form_end(@_) if (defined(&theme_ui_form_end));
my ($buttons, $width, $nojs) = @_;
my $rv;
if ($buttons && @$buttons) {
	$rv .= &_ui_form_end_buttons_table($buttons, $width);
	}
$rv .= "</form>\n";
return $rv.&_ui_form_end_nojs($nojs);
}

=head2 ui_form_end_side_by_side(form-id, [&leftbuttons], [&rightbuttons], [width], [nojs])

Returns HTML for the end of a form with button groups aligned to the left
and right. The left buttons use the same format as ui_form_end and are linked
back to the main form by the HTML5 C<form> attribute, allowing the right side
to contain separate forms or custom HTML without invalid nesting.

=item form-id - HTML id of the form started by ui_form_start.

=item leftbuttons - Buttons for the left side, in the same format as ui_form_end.

=item rightbuttons - Optional buttons or HTML for the right side. Each element
may be either a ui_form_end button array ref or raw HTML.

=item width - Optional CSS width for the action bar. Defaults to 100%.

=item nojs - Set to 1 to suppress ui_opt_textbox re-enable JavaScript.

=cut
sub ui_form_end_side_by_side
{
$ui_formcount++;
return &theme_ui_form_end_side_by_side(@_)
	if (defined(&theme_ui_form_end_side_by_side));
my ($formid, $leftbuttons, $rightbuttons, $width, $nojs) = @_;
my $rv;
$rv .= "</form>\n";
if (($leftbuttons && @$leftbuttons) || ($rightbuttons && @$rightbuttons)) {
	$rv .= &_ui_form_end_side_by_side_css();
	$rv .= "<div class='ui_form_end_side_by_side'".
	       " style='width:".&quote_escape($width || "100%")."'>\n";
	if ($leftbuttons && @$leftbuttons) {
		$rv .= "<div class='ui_form_end_side ui_form_end_side_left'>\n".
		       &_ui_form_end_buttons_table($leftbuttons, undef, $formid,
						   "ui_form_end_buttons_left").
		       "</div>\n";
		}
	if ($rightbuttons && @$rightbuttons) {
		$rv .= "<div class='ui_form_end_side ui_form_end_side_right'>\n".
		       &_ui_form_end_buttons_table($rightbuttons, undef, undef,
						   "ui_form_end_buttons_right").
		       "</div>\n";
		}
	$rv .= "</div>\n";
	}
$rv .= &_ui_form_end_nojs($nojs);
return $rv;
}

=head2 ui_form_grouped_buttons(&groups, [width])

Returns HTML for a responsive row of submit buttons, without closing the form.
Each button uses the same array format as C<ui_form_end>.

Pass an array of button groups. A group can be a normal button list, or a list
of button lists when you want a visible gap between sets of buttons. Groups are
spread across the row when there is room, and wrap on narrow screens. Buttons
inside the same list stay visually joined.

Example :

  my @save_buttons = ([ undef, $text{'save'} ]);
  my @control_buttons = ([ 'start', $text{'start'} ],
                         [ 'stop', $text{'stop'} ]);
  my @delete_buttons = ([ 'delete', $text{'delete'} ]);

  print &ui_form_grouped_buttons([
    [ \@save_buttons, \@control_buttons ],
    \@delete_buttons,
    ]);

=cut
sub ui_form_grouped_buttons
{
return &theme_ui_form_grouped_buttons(@_) if (defined(&theme_ui_form_grouped_buttons));
my ($groups, $width) = @_;
$groups ||= [ ];
my @groups = grep { $_ && ref($_) eq 'ARRAY' && @$_ } @$groups;
return "" if (!@groups);

my %attrs = ( 'class' => 'ui_form_grouped_buttons' );
$attrs{'style'} = "width:$width" if ($width);
my $rv = &_ui_form_grouped_buttons_css();
$rv .= &ui_tag_start('div', \%attrs);
foreach my $group (@groups) {
	$rv .= &_ui_form_grouped_buttons_group($group);
	}
$rv .= &ui_tag_end('div');
return $rv;
}

sub _ui_form_end_buttons_table
{
my ($buttons, $width, $formid, $class) = @_;
return "" if (!$buttons || !@$buttons);
my $rv = "<table class='ui_form_end_buttons".
	 ($class ? " $class" : "")."' ".
	 ($width ? "width='$width'" : "")."><tr>\n";
my $b;
foreach $b (@$buttons) {
	if (ref($b)) {
		my $tags = $b->[4];
		if ($formid && (!$tags || $tags !~ /\bform\s*=/i)) {
			$tags .= ($tags ? " " : "").
				 "form=\"".&quote_escape($formid)."\"";
			}
		$rv .= "<td".(!$width ? "" :
			      $b eq $buttons->[0] ? " align='left'" :
			      $b eq $buttons->[@$buttons-1] ?
				" align='right'" : " align='center'").">".
		       &ui_submit($b->[1], $b->[0], $b->[3], $tags).
		       ($b->[2] ? " ".$b->[2] : "")."</td>\n";
		}
	elsif ($b) {
		$rv .= "<td>$b</td>\n";
		}
	else {
		$rv .= "<td>&nbsp;&nbsp;</td>\n";
		}
	}
$rv .= "</tr></table>\n";
return $rv;
}

sub _ui_form_grouped_buttons_group
{
my ($group) = @_;
my @clusters = &_ui_form_grouped_buttons_clusters($group);
return "" if (!@clusters);
my $rv = &ui_tag_start('div', { 'class' => 'ui_form_grouped_group' });
foreach my $cluster (@clusters) {
	$rv .= &_ui_form_grouped_buttons_cluster($cluster);
	}
$rv .= &ui_tag_end('div');
return $rv;
}

sub _ui_form_grouped_buttons_clusters
{
my ($group) = @_;
return ( ) if (!$group || ref($group) ne 'ARRAY' || !@$group);
foreach my $item (@$group) {
	next if (!defined($item));
	return ref($item) eq 'ARRAY' &&
	       (!@$item || ref($item->[0]) eq 'ARRAY') ?
		grep { $_ && ref($_) eq 'ARRAY' && @$_ } @$group :
		( $group );
	}
return ( );
}

sub _ui_form_grouped_buttons_cluster
{
my ($buttons) = @_;
return "" if (!$buttons || !@$buttons);
my $rv = &ui_tag_start('span', { 'class' => 'ui_form_grouped_cluster' });
foreach my $b (@$buttons) {
	next if (!defined($b));
	if (ref($b)) {
		my $submit = &ui_submit($b->[1], $b->[0], $b->[3], $b->[4]);
		chomp($submit);
		$rv .= $submit;
		$rv .= $b->[2] ? " ".$b->[2] : "";
		}
	elsif ($b) {
		$rv .= $b;
		}
	}
$rv .= &ui_tag_end('span');
return $rv;
}

sub _ui_form_end_side_by_side_css
{
return "" if ($ui_form_end_side_by_side_donecss++);
return <<'EOF';
<style type='text/css'>
.ui_form_end_side_by_side {
	display: flex;
	flex-wrap: wrap;
	align-items: flex-start;
	justify-content: space-between;
	gap: 0 5px;
}
.ui_form_end_side_by_side .ui_form_end_side_left {
	flex: 1 1 auto;
	min-width: 0;
}
.ui_form_end_side_by_side .ui_form_end_side_right {
	flex: 0 0 auto;
}
.ui_form_end_side_by_side .ui_form_end_buttons {
	width: auto;
}
</style>
EOF
}

sub _ui_form_grouped_buttons_css
{
return "" if ($ui_form_grouped_buttons_donecss++);
my $css = <<'EOF';
.ui_form_grouped_buttons {
	display: flex;
	flex-wrap: wrap;
	gap: 0.5em 0.45em;
	align-items: flex-start;
	justify-content: space-between;
	width: 100%;
}
.ui_form_grouped_group {
	display: flex;
	flex-wrap: wrap;
	flex: 0 0 auto;
	align-items: center;
	width: max-content;
	max-width: 100%;
	margin: 0 -0.45em -0.45em 0;
}
.ui_form_grouped_cluster {
	display: flex;
	flex-wrap: wrap;
	align-items: center;
	max-width: 100%;
	margin: 0 0.45em 0 0;
}
.ui_form_grouped_cluster .ui_submit {
	margin: 0 0 0.45em 0;
}
EOF
return &ui_tag('style', $css, { 'type' => 'text/css' });
}

sub _ui_form_end_nojs
{
my ($nojs) = @_;
if ( !$nojs ) {
    # When going back to a form, re-enable any text fields generated by
    # ui_opt_textbox that aren't in the default state.
    my $rv = "<script type='text/javascript'>\n";
    $rv .= "(function () {\n";
    $rv .= "function restore() {\n";
    $rv .= "const opts = document.getElementsByClassName('ui_opt_textbox');\n";
    $rv .= "for(let i=0; i<opts.length; i++) {\n";
    $rv .= "  opts[i].disabled = document.getElementsByName(opts[i].name+'_def')[0].checked;\n";
    $rv .= "}\n";
    $rv .= "}\n";
    # Disabling inputs during a history load prevents their values being restored.
    $rv .= "const navigation = window.performance && performance.getEntriesByType && performance.getEntriesByType('navigation')[0];\n";
    $rv .= "if (!navigation || navigation.type !== 'back_forward') restore();\n";
    # Native history restores radio values after the page's scripts have run.
    # One listener handles all forms, including forms loaded by theme navigation.
    $rv .= "if (!window.webminOptTextboxHistoryReady) {\n";
    $rv .= "  window.webminOptTextboxHistoryReady = true;\n";
    $rv .= "  window.addEventListener('pageshow', function() { setTimeout(restore, 0); });\n";
    $rv .= "}\n";
    $rv .= "})();\n";
    $rv .= "</script>\n";
    return $rv;
    }
return "";
}

=head2 ui_textbox(name, value, size, [disabled?], [maxlength], [tags], [class])

Returns HTML for a text input box. The parameters are :

=item name - Name for this input.

=item value - Initial contents for the text box.

=item size - Desired width in characters.

=item disabled - Set to 1 if this text box should be disabled by default.

=item maxlength - Maximum length of the string the user is allowed to input.

=item tags - Additional HTML attributes for the <input> tag.

=cut
sub ui_textbox
{
return &theme_ui_textbox(@_) if (defined(&theme_ui_textbox));
my ($name, $value, $size, $dis, $max, $tags, $cls) = @_;
$cls ||= "";
$cls = " $cls" if ($cls);
$size = &ui_max_text_width($size);
return "<input class='ui_textbox$cls' type='text' ".
       "name=\"".&html_escape($name)."\" ".
       "id=\"".&html_escape($name)."\" ".
       "value=\"".&html_escape($value)."\" ".
       "size='$size'".($dis ? " disabled='true'" : "").
       ($max ? " maxlength='$max'" : "").
       ($tags ? " ".$tags : "").">";
}

=head2 ui_filebox(name, value, size, [disabled?], [maxlength], [tags], [dir-only])

Returns HTML for a text box for choosing a file. Parameters are the same
as ui_textbox, except for the extra dir-only option which limits the chooser
to directories.

=cut
sub ui_filebox
{
return &theme_ui_filebox(@_) if (defined(&theme_ui_filebox));
my ($name, $value, $size, $dis, $max, $tags, $dironly) = @_;
return &ui_textbox($name, $value, $size, $dis, $max, $tags)."&nbsp;".
       &file_chooser_button($name, $dironly);
}

=head2 ui_bytesbox(name, bytes, [size], [disabled?], [tags], [defaultunits], [maxunits])

Returns HTML for entering a number of bytes, but with friendly kB/MB/GB
options. May truncate values to 2 decimal points! The parameters are :

=item name - Name for this input.

=item bytes - Initial number of bytes to show.

=item size - Desired width of the text box part.

=item disabled - Set to 1 if this text box should be disabled by default.

=item tags - Additional HTML attributes for the <input> tag.

=item defaultunits - Units mode selected by default

=item maxunits - Largest unit multiplier to offer, such as 1024**3 for GiB.
Defaults to all units. Larger values are displayed in this unit.

=cut
sub ui_bytesbox
{
my ($name, $bytes, $size, $dis, $tags, $defaultunits, $maxunits) = @_;
my $units = 1;
my $omorfi_unit;

if ($bytes eq '' && $defaultunits) {
	$units = $maxunits && $defaultunits > $maxunits ? $maxunits : $defaultunits;
	}
else {
	for(my $i=1; $i<=4; $i++) {
		my $u = 1024**$i;
		# Keep the value intact when callers restrict the displayed units.
		last if ($maxunits && $u > $maxunits);
		if ($bytes >= $u) {
			$units = $u;
			$omorfi_unit = $units
				if ($bytes % $u == 0 && $bytes/$u <= $u);
			}
		}
	$units = $omorfi_unit
		if ($omorfi_unit && $bytes*4 % $units != 0);
	}
if ($bytes ne "") {
	$bytes = sprintf("%.2f", ($bytes*1.0)/$units);
	$bytes =~ s/\.00$//;
	# Remove trailing zeros in decimal part
	$bytes =~ s/(\.\d*?[1-9])0+$/$1/;
	}
$size = &ui_max_text_width($size || 8);
return &ui_tag('span',
       &ui_textbox($name, $bytes, $size, $dis, undef, $tags)." ".
       &ui_select($name."_units", $units,
		 [ grep { !$maxunits || $_->[0] <= $maxunits }
		   [ 1, $text{"nice_size_b"} ],
		   [ 1024, $text{"nice_size_kiB"} ],
		   [ 1024*1024, $text{"nice_size_MiB"} ],
		   [ 1024*1024*1024, $text{"nice_size_GiB"} ],
		   [ 1024*1024*1024*1024, $text{"nice_size_TiB"} ],
		   [ 1024*1024*1024*1024*1024, $text{"nice_size_PiB"} ] ], undef, undef, undef, $dis), { class => 'ui_bytesbox' });
}

=head2 ui_upload(name, size, [disabled?], [tags])

Returns HTML for a file upload input, for use in a form with the form-data
method. The parameters are :

=item name - Name for this input.

=item size - Desired width in characters.

=item disabled - Set to 1 if this text box should be disabled by default.

=item tags - Additional HTML attributes for the <input> tag.

=item multiple - Set to 1 to allow uploading of multiple files

=cut
sub ui_upload
{
return &theme_ui_upload(@_) if (defined(&theme_ui_upload));
my ($name, $size, $dis, $tags, $multiple) = @_;
$size = &ui_max_text_width($size);
return "<input class='ui_upload' type='file' ".
       "name=\"".&quote_escape($name)."\" ".
       "id=\"".&quote_escape($name)."\" ".
       "size='$size'".
       ($dis ? " disabled='true'" : "").
       ($multiple ? " multiple" : "").
       ($tags ? " ".$tags : "").">";
}

=head2 ui_password(name, value, size, [disabled?], [maxlength], [tags])

Returns HTML for a password text input. Parameters are the same as ui_textbox,
and behaviour is identical except that the user's input is not visible.

=cut
sub ui_password
{
return &theme_ui_password(@_) if (defined(&theme_ui_password));
my ($name, $value, $size, $dis, $max, $tags) = @_;
$size = &ui_max_text_width($size);
return "<input class='ui_password' type='password' ".
       "name=\"".&quote_escape($name)."\" ".
       "id=\"".&quote_escape($name)."\" ".
       ($value ne "" ? "value=\"".&quote_escape($value)."\" " : "").
       "size='$size'".($dis ? " disabled='true'" : "").
       ($max ? " maxlength='$max'" : "").
       ($tags ? " ".$tags : "").">";
}

=head2 ui_hidden(name, value, [formid])

Returns HTML for a hidden field with the given name and value.

=cut
sub ui_hidden
{
return &theme_ui_hidden(@_) if (defined(&theme_ui_hidden));
my ($name, $value, $formid) = @_;
return "<input class='ui_hidden' type='hidden' ".
       "name=\"".&quote_escape($name)."\" ".
       "id=\"".&quote_escape($name)."\" ".
       "value=\"".&quote_escape($value)."\"".
       ($formid ? " form=\"$formid\"" : "").">\n";
}

=head2 ui_select(name, value|&values, &options, [size], [multiple], [add-if-missing], [disabled?], [tags])

Returns HTML for a drop-down menu or multiple selection list. The parameters
are :

=item name - Name for this input.

=item value - Either a single initial value, or an array reference of values if this is a multi-select list.

=item options - An array reference of possible options. Each element can either be a scalar, or a two-element array ref containing a submitted value and displayed text.

=item size - Desired vertical size in rows, which defaults to 1. For multi-select lists, this must be set to something larger.

=item multiple - Set to 1 for a multi-select list, 0 for single.

=item add-if-missing - If set to 1, any value that is not in the list of options will be automatically added (and selected).

=item disabled - Set to 1 to disable this input.

=item tags - Additional HTML attributes for the <select> input.

For a borderless single select that inherits the surrounding text style,
wrap the returned HTML in a span with class ui_select_inline. A label
with the same class can wrap both the label text and select without an
explicit control ID. Add ui_select_inline_underlined to the wrapper to
underline the selected text. Call ui_page_assets() if the page does not
already load the widget styles.

=cut
sub ui_select
{
return &theme_ui_select(@_) if (defined(&theme_ui_select));
my ($name, $value, $opts, $size, $multiple, $missing, $dis, $tags) = @_;
my $rv;
$rv .= "<select class='ui_select' ".
       "name=\"".&quote_escape($name)."\" ".
       "id=\"".&quote_escape($name)."\" ".
       ($size ? " size='$size'" : "").
       ($multiple ? " multiple" : "").
       ($dis ? " disabled=true" : "").($tags ? " ".$tags : "").">\n";
my ($o, %opt, $s);
my %sel = ref($value) ? ( map { $_, 1 } @$value ) : ( $value, 1 );
foreach $o (@$opts) {
	$o = [ $o ] if (!ref($o));
	$rv .= "<option value=\"".&quote_escape($o->[0])."\"".
	       ($sel{$o->[0]} ? " selected" : "").($o->[2] ne '' ? " ".$o->[2] : "").">".
	       &html_escape($o->[1] || $o->[0], 1)."</option>\n";
	$opt{$o->[0]}++;
	}
foreach $s (keys %sel) {
	if (!$opt{$s} && $missing) {
		$rv .= "<option value=\"".&quote_escape($s)."\"".
		       " selected>".($s eq "" ? "&nbsp;" : &html_escape($s, 1))."</option>\n";
		}
	}
$rv .= "</select>\n";
return $rv;
}

=head2 ui_multi_select(name, &values, &options, size, [add-if-missing], [disabled?], [options-title, values-title], [width])

Returns HTML for selecting many of many from a list. By default, this is
implemented using two <select> lists and Javascript buttons to move elements
between them. The resulting input value is \n separated. ui_multi_select_list
offers a searchable checkbox list with the same values and submission format.

Parameters are :

=item name - HTML name for this input.

=item values - An array reference of two-element array refs, containing the submitted values and descriptions of items that are selected by default.

=item options - An array reference of two-element array refs, containing the submitted values and descriptions of items that the user can select from.

=item size - Vertical size in rows.

=item add-if-missing - If set to 1, any entries that are in values but not in options will be added automatically.

=item disabled - Set to 1 to disable this input by default.

=item options-title - Optional text to appear above the list of options.

=item values-title - Optional text to appear above the list of selected values.

=item width - Optional width of the two lists in pixels.

=cut
sub ui_multi_select
{
return &theme_ui_multi_select(@_) if (defined(&theme_ui_multi_select));
my ($name, $values, $opts, $size, $missing, $dis,
       $opts_title, $vals_title, $width) = @_;
my $rv;
my %already = map { $_->[0], $_ } @$values;
my $leftover = [ grep { !$already{$_->[0]} } @$opts ];
if ($missing) {
	my %optsalready = map { $_->[0], $_ } @$opts;
	push(@$opts, grep { !$optsalready{$_->[0]} } @$values);
	}
if (!defined($width)) {
	$width = "200";
	}
$width .= "px" if ($width =~ /^\d+$/);
my $wstyle = $width ? "style='min-width:$width'" : "";

if (!$main::ui_multi_select_donejs++) {
	$rv .= &ui_multi_select_javascript();
	}
$rv .= "<table cellpadding=0 cellspacing=0 class='ui_multi_select'>";
if (defined($opts_title)) {
	$rv .= "<tr class='ui_multi_select_heads'>".
	       "<td><b>$opts_title</b></td> ".
	       "<td></td><td><b>$vals_title</b></td></tr>";
	}
$rv .= "<tr class='ui_multi_select_row'>";
$rv .= "<td>".&ui_select($name."_opts", [ ], $leftover,
			 $size, 1, 0, $dis, $wstyle)."</td>\n";
$rv .= "<td>".&ui_button("&#x25B6;", $name."_add", $dis,
		 "onClick='multi_select_move(\"$name\", form, 1)'")."<br>".
	      &ui_button("&#x25C0;", $name."_remove", $dis,
		 "onClick='multi_select_move(\"$name\", form, 0)'")."</td>\n";
$rv .= "<td>".&ui_select($name."_vals", [ ], $values,
			 $size, 1, 0, $dis, $wstyle)."</td>\n";
$rv .= "</tr></table>\n";
$rv .= &ui_hidden($name, join("\n", map { $_->[0] } @$values));
return $rv;
}

=head2 ui_multi_select_javascript

Returns <script> section for left/right select boxes. For internal use only.

=cut
sub ui_multi_select_javascript
{
return &theme_ui_multiselect_javascript()
	if (defined(&theme_ui_multiselect_javascript));
return <<EOF;
<script type='text/javascript'>
// Move an element from the options list to the values list, or vice-versa
function multi_select_move(name, f, dir)
{
var opts = f.elements[name+"_opts"];
var vals = f.elements[name+"_vals"];
var opts_idx = opts.selectedIndex;
var vals_idx = vals.selectedIndex;
if (dir == 1 && opts_idx >= 0) {
	// Moving from options to selected list
	for(var i=0; i<opts.options.length; i++) {
		var o = opts.options[i];
		if (o.selected) {
			o.selected = false;
			vals.add(o, 0);
			i--;
			}
		}
	}
else if (dir == 0 && vals_idx >= 0) {
	// Moving the other way
	for(var i=0; i<vals.options.length; i++) {
		var o = vals.options[i];
		if (o.selected) {
			o.selected = false;
			opts.add(o, 0);
			i--;
			}
		}
	}
// Fill in hidden field
var hid = f.elements[name];
if (hid) {
	var hv = new Array();
	for(var i=0; i<vals.options.length; i++) {
		hv.push(vals.options[i].value);
		}
	hid.value = hv.join("\\n");
	}
}
</script>
EOF
}

=head2 ui_radio(name, value, &options, [disabled?])

Returns HTML for a series of radio buttons, of which one can be selected. The
parameters are :

=item name - HTML name for the radio buttons.

=item value - Value of the button that is selected by default.

=item options - Array ref of radio button options, each of which is an array ref containing the submitted value and description for each button.

=item disabled - Set to 1 to disable all radio buttons by default.

=cut
sub ui_radio
{
return &theme_ui_radio(@_) if (defined(&theme_ui_radio));
my ($name, $value, $opts, $dis) = @_;
my $rv;
my $o;
foreach $o (@$opts) {
	my $id = &quote_escape($name."_".$o->[0]);
	my $label = $o->[1] || $o->[0];
	my $after;
	if ($label =~ /^([\000-\377]*?)((<a\s+href|<input|<select|<textarea|<span|<br|<p)[\000-\377]*)$/i) {
		$label = $1;
		$after = $2;
		}
	my $option = "<input class='ui_radio' type='radio' ".
	       "name=\"".&quote_escape($name)."\" ".
               "value=\"".&quote_escape($o->[0])."\"".
	       ($o->[0] eq $value ? " checked" : "").
	       ($dis ? " disabled='true'" : "").
	       " id=\"$id\"".
	       ($o->[2] ? " ".$o->[2] : "")."> ";
	# A label without text would only add space after the button
	$option .= "<label for=\"$id\">$label</label>" if ($label =~ /\S/);
	# A theme can wrap a button and its label
	$option = &theme_ui_radio_option($option)
		if (defined(&theme_ui_radio_option) && $label =~ /\S/);
	$rv .= $option.$after."\n";
	}
return $rv;
}

=head2 ui_yesno_radio(name, value, [yes], [no], [disabled?])

Like ui_radio, but always displays just two inputs (yes and no). The parameters
are :

=item name - HTML name of the inputs.

=item value - Option selected by default, typically 1 or 0.

=item yes - The value for the yes option, defaulting to 1.

=item no - The value for the no option, defaulting to 0.

=item disabled - Set to 1 to disable all radio buttons by default.

=cut
sub ui_yesno_radio
{
my ($name, $value, $yes, $no, $dis) = @_;
return &theme_ui_yesno_radio(@_) if (defined(&theme_ui_yesno_radio));
$yes = 1 if (!defined($yes));
$no = 0 if (!defined($no));
if ( $value =~ /^[0-9,.E]+$/ || !$value) {
        $value = int($value);
}
return &ui_radio($name, $value, [ [ $yes, $text{'yes'} ],
				  [ $no, $text{'no'} ] ], $dis);
}

=head2 ui_radio_row(name, value, &arrref, [new-line])

Radio buttons, with a HTML elements places after each one, and
dependent HTML elements disabled if the radio button is not selected.

=item name - HTML name of the inputs.

=item value - Option selected by default, typically 1 or 0.

=item array reference of elements, each containing a submited value and displayed HTML.

Array reference of elements, each containing:

  1. The value for the radio button
  2. An array reference of HTML elements to be displayed after the radio button
    2.1. A label for the radio button
    2.2. A list (array) of HTML elements to be displayed after the radio button

=item newline - Set to 1 to start a new line after each radio button.

=cut
sub ui_radio_row
{
return &theme_ui_radio_row(@_) if (defined(&theme_ui_radio_row));
my ($name, $value, $arrref, $newline) = @_;
$newline = "<br>" if ($newline == 1);
my $id = &substitute_pattern('[a-f0-9]{20}');
my $rv = "<span class='ui_radio_row_wrap ui_radio_row_wrap_${id}'>";
for (my $i = 0; $i < @$arrref; $i++) {
	$rv .= &ui_radio($name, $value, [ [ $arrref->[$i]->[0], $arrref->[$i]->[1]->[0] ] ], $dis);
	shift @{$arrref->[$i]->[1]};
	my $arrref_html = join('', map { "<span class='ui_radio_row_inner_${i}'>$_</span>" }
		@{$arrref->[$i]->[1]});
	$rv .= "<span class='ui_radio_row ui_radio_row_$arrref->[$i]->[0]'>".
	 		$arrref_html.
	 	"</span>" if ($arrref->[$i]->[1]->[0]);
	$rv .= $newline;
	}
$rv .= "</span>";
my $js = <<EOF;
<script type='text/javascript'>
!function(){const e="ui_radio_row",t='[type="radio"]',n=document.querySelector("."+e+"_wrap_$id"),c=n.querySelectorAll("input"+t),o=n.querySelector("input"+t+":checked"),i=new Event("input");c.forEach((function(c){c.addEventListener("input",(function(){n.querySelectorAll("select, input:not("+t+")").forEach((function(e){e.disabled=!1})),c.checked&&n.querySelectorAll("."+e+":not(."+e+"_"+this.value+") select, ."+e+":not(."+e+"_"+this.value+") input:not("+t+")").forEach((function(e){e.disabled=!0}))}))})),o.dispatchEvent(i)}();
</script>
EOF
return $rv.$js;
}

=head2 ui_checkbox(name, value, label, selected?, [tags], [disabled?])

Returns HTML for a single checkbox. Parameters are :

=item name - HTML name of the checkbox.

=item value - Value that will be submitted if it is checked.

=item label - Text to appear next to the checkbox.

=item selected - Set to 1 for it to be checked by default.

=item tags - Additional HTML attributes for the <input> tag.

=item disabled - Set to 1 to disable the checkbox by default.

=cut
sub ui_checkbox
{
return &theme_ui_checkbox(@_) if (defined(&theme_ui_checkbox));
my ($name, $value, $label, $sel, $tags, $dis) = @_;
my $after;
if ($label =~ /^([^<]*)(<[\000-\377]*)$/) {
	$label = $1;
	$after = $2;
	}
return "<input class='ui_checkbox' type='checkbox' ".
       "name=\"".&quote_escape($name)."\" ".
       "value=\"".&quote_escape($value)."\" ".
       ($sel ? " checked" : "").($dis ? " disabled='true'" : "").
       " id=\"".&quote_escape("${name}_${value}")."\"".
       ($tags ? " ".$tags : "")."> ".
       ($label eq "" ? $after :
	 "<label for=\"".&quote_escape("${name}_${value}").
	 "\">$label</label>$after")."\n";
}

=head2 ui_oneradio(name, value, label, selected?, [tags], [disabled?])

Returns HTML for a single radio button. The parameters are :

=item name - HTML name of the radio button.

=item value - Value that will be submitted if it is selected.

=item label - Text to appear next to the button.

=item selected - Set to 1 for it to be selected by default.

=item tags - Additional HTML attributes for the <input> tag.

=item disabled - Set to 1 to disable the radio button by default.

=cut
sub ui_oneradio
{
return &theme_ui_oneradio(@_) if (defined(&theme_ui_oneradio));
my ($name, $value, $label, $sel, $tags, $dis) = @_;
my $id = &quote_escape("${name}_${value}");
my $after;
if ($label =~ /^([^<]*)(<[\000-\377]*)$/) {
	$label = $1;
	$after = $2;
	}
my $ret = "<input class='ui_radio' type='radio' name=\"".&quote_escape($name)."\" ".
       "value=\"".&quote_escape($value)."\" ".
       ($sel ? " checked" : "").($dis ? " disabled='true'" : "").
       " id=\"$id\"".
       ($tags ? " ".$tags : "").">";
    $ret .= " <label for=\"$id\">$label</label>" if ($label ne '');
    $ret .= "$after\n";
    return $ret;
}

=head2 ui_textarea(name, value, rows, cols, [wrap], [disabled?], [tags])

Returns HTML for a multi-line text input. The function parameters are :

=item name - Name for this HTML <textarea>.

=item value - Default value. Multiple lines must be separated by \n.

=item rows - Number of rows, in lines.

=item cols - Number of columns, in characters.

=item wrap - Wrapping mode. Can be one of soft, hard or off.

=item disabled - Set to 1 to disable this text area by default.

=item tags - Additional HTML attributes for the <textarea> tag.

=cut
sub ui_textarea
{
return &theme_ui_textarea(@_) if (defined(&theme_ui_textarea));
my ($name, $value, $rows, $cols, $wrap, $dis, $tags) = @_;
$cols = &ui_max_text_width($cols, 1);
return "<textarea class='ui_textarea' ".
       "name=\"".&quote_escape($name)."\" ".
       "id=\"".&quote_escape($name)."\" ".
       "rows='$rows' cols='$cols'".($wrap ? " wrap='$wrap'" : "").
       ($dis ? " disabled='true'" : "").
       ($tags ? " $tags" : "").">".
       &html_escape($value).
       "</textarea>";
}

=head2 ui_user_textbox(name, value, [form], [disabled?], [tags])

Returns HTML for an input for selecting a Unix user. Parameters are the
same as ui_textbox.

=cut
sub ui_user_textbox
{
my ($name, $value, $form, $dis, $tags) = @_;
return &theme_ui_user_textbox(@_) if (defined(&theme_ui_user_textbox));
return &ui_textbox($name, $value, 13, $dis, undef, $tags)." ".
       &user_chooser_button($name, 0, $form);
}

=head2 ui_users_textbox(name, value, [form], [disabled?], [tags])

Returns HTML for an input for selecting multiple Unix users. Parameters are the
same as ui_textbox.

=cut
sub ui_users_textbox
{
my ($name, $value, $form, $dis, $tags) = @_;
return &theme_ui_users_textbox(@_) if (defined(&theme_ui_users_textbox));
return &ui_textbox($name, $value, 60, $dis, undef, $tags)." ".
       &user_chooser_button($name, 1, $form);
}

=head2 ui_group_textbox(name, value, [form], [disabled?], [tags])

Returns HTML for an input for selecting a Unix group. Parameters are the
same as ui_textbox.

=cut
sub ui_group_textbox
{
my ($name, $value, $form, $dis, $tags) = @_;
return &theme_ui_group_textbox(@_) if (defined(&theme_ui_group_textbox));
return &ui_textbox($name, $value, 13, $dis, undef, $tags)." ".
       &group_chooser_button($name, 0, $form);
}

=head2 ui_groups_textbox(name, value, [form], [disabled?], [tags])

Returns HTML for an input for selecting Unix groups. Parameters are the
same as ui_textbox.

=cut
sub ui_groups_textbox
{
my ($name, $value, $form, $dis, $tags) = @_;
return &theme_ui_groups_textbox(@_) if (defined(&theme_ui_groups_textbox));
return &ui_textbox($name, $value, 60, $dis, undef, $tags)." ".
       &group_chooser_button($name, 1, $form);
}

=head2 ui_opt_textbox(name, value, size, option1, [option2], [disabled?], [&extra-fields], [max])

Returns HTML for a text field that is optional, implemented by default as
a field with radio buttons next to it. The parameters are :

=item name - HTML name for the text box. The radio buttons will have the same name, but with _def appended.

=item value - Initial value, or undef if you want the default radio button selected initially.

=item size - Width of the text box in characters.

=item option1 - Text for the radio button for selecting that no input is being given, such as 'Default'.

=item option2 - Text for the radio button for selecting that you will provide input.

=item disabled - Set to 1 to disable this input by default.

=item extra-fields - An optional array ref of field names that should be disabled by Javascript when this field is disabled.

=item max - Optional maximum allowed input length, in characters.

=item tags - Additional HTML attributes for the text box

=item type - HTML input type, which defaults to "text"

=cut
sub ui_opt_textbox
{
return &theme_ui_opt_textbox(@_) if (defined(&theme_ui_opt_textbox));
my ($name, $value, $size, $opt1, $opt2, $dis, $extra, $max, $tags, $type) = @_;
$type ||= "text";
my $dis1 = &js_disable_inputs([ $name, @$extra ], [ ]);
my $dis2 = &js_disable_inputs([ ], [ $name, @$extra ]);
my $rv;
$size = &ui_max_text_width($size);
$rv .= &ui_radio($name."_def", $value eq '' ? 1 : 0,
		 [ [ 1, $opt1, "onClick='$dis1'" ],
		   [ 0, $opt2 || " ", "onClick='$dis2'" ] ], $dis)."\n";
$rv .= "<input class='ui_opt_textbox' type='$type' ".
       "name=\"".&quote_escape($name)."\" ".
       "id=\"".&quote_escape($name)."\" ".
       "size=$size value=\"".&quote_escape($value)."\"".
       ($dis ? " disabled='true'" : "").
       ($max ? " maxlength='$max'" : "").
       ($tags ? " ".$tags : "").">";
return $rv;
}

=head2 ui_submit(label, [name], [disabled?], [tags])

Returns HTML for a form submit button. Parameters are :

=item label - Text to appear on the button.

=item name - Optional HTML name for the button. Useful if the CGI it submits to needs to know which of several buttons was clicked.

=item disabled - Set to 1 if this button should be disabled by default.

=item tags - Additional HTML attributes for the <input> tag.

=cut
sub ui_submit
{
return &theme_ui_submit(@_) if (defined(&theme_ui_submit));
my ($label, $name, $dis, $tags) = @_;
return "<input class='ui_submit' type='submit'".
       ($name ne '' ? " name=\"".&quote_escape($name)."\"" : "").
       ($name ne '' ? " id=\"".&quote_escape($name)."\"" : "").
       " value=\"".&quote_escape($label)."\"".
       ($dis ? " disabled='true'" : "").
       ($tags ? " ".$tags : "").">\n";
}

=head2 ui_reset(label, [disabled?], [tags])

Returns HTML for a form reset button, which clears all fields when clicked.
Parameters are :

=item label - Text to appear on the button.

=item disabled - Set to 1 if this button should be disabled by default.

=item tags - Additional HTML attributes for the <input> tag.

=cut
sub ui_reset
{
return &theme_ui_reset(@_) if (defined(&theme_ui_reset));
my ($label, $dis, $tags) = @_;
return "<input class='ui_reset' type='reset' value=\"".&quote_escape($label)."\"".
       ($dis ? " disabled='true'" : "").
       ($tags ? " ".$tags : "").">\n";
}

=head2 ui_button(label, [name], [disabled?], [tags])

Returns HTML for a form button, which doesn't do anything when clicked unless
you add some Javascript to it. The parameters are :

=item label - Text to appear on the button.

=item name - HTML name for this input.

=item disabled - Set to 1 if this button should be disabled by default.

=item tags - Additional HTML attributes for the <input> tag, typically Javascript inside an onClick attribute.

=cut
sub ui_button
{
return &theme_ui_button(@_) if (defined(&theme_ui_button));
my ($label, $name, $dis, $tags) = @_;
return "<input class='ui_button' type='button'".
       ($name ne '' ? " name=\"".&quote_escape($name)."\"" : "").
       ($name ne '' ? " id=\"".&quote_escape($name)."\"" : "").
       " value=\"".&quote_escape($label)."\"".
       ($dis ? " disabled='true'" : "").
       ($tags ? " ".$tags : "").">\n";
}

=head2 ui_date_input(day, month, year, day-name, month-name, year-name, [disabled?])

Returns HTML for a date-selection field, with day, month and year inputs.
The parameters are :

=item day - Initial day of the month.

=item month - Initial month of the year, indexed from 1.

=item year - Initial year, four-digit.

=item day-name - Name of the day input field.

=item month-name - Name of the month select field.

=item year-name - Name of the year input field.

=item disabled - Set to 1 to disable all fields by default.

=cut
sub ui_date_input
{
return &theme_ui_date_input(@_) if (defined(&theme_ui_date_input));
my ($day, $month, $year, $dayname, $monthname, $yearname, $dis) = @_;
# The fields are named for screen readers and as placeholders
my ($daylabel, $monthlabel, $yearlabel) =
	map { &quote_escape($text{"chooser_$_"}) } qw(day month year);
my $rv;
$rv .= "<span class='ui_data ui_date_input'>";
$rv .= &ui_textbox($dayname, $day, 3, $dis, undef,
		   "inputmode='numeric' aria-label='$daylabel' placeholder='$daylabel'");
$rv .= "/";
$rv .= &ui_select($monthname, $month,
		  [ map { [ $_, $text{"smonth_$_"} ] } (1 .. 12) ],
		  1, 0, 0, $dis, "aria-label='$monthlabel'");
$rv .= "/";
$rv .= &ui_textbox($yearname, $year, 5, $dis, undef,
		   "inputmode='numeric' aria-label='$yearlabel' placeholder='$yearlabel'");
$rv .= "</span>";
return $rv;
}

=head2 ui_buttons_start

Returns HTML for the start of a block of action buttons with descriptions, as
generated by ui_buttons_row. Some example code :

  print ui_buttons_start();
  print ui_buttons_row('start.cgi', 'Start server',
                       'Click this button to start the server process');
  print ui_buttons_row('stop.cgi', 'Stop server',
                       'Click this button to stop the server process');
  print ui_buttons_end();

=cut
sub ui_buttons_start
{
return &theme_ui_buttons_start(@_) if (defined(&theme_ui_buttons_start));
return "<table width='100%' class='ui_buttons_table'>\n";
}

=head2 ui_buttons_end

Returns HTML for the end of a block started by ui_buttons_start.

=cut
sub ui_buttons_end
{
return &theme_ui_buttons_end(@_) if (defined(&theme_ui_buttons_end));
return "</table>\n";
}

=head2 ui_buttons_row(script, button-label, description, [hiddens], [after-submit], [before-submit], [postmethod], [single-cell], [disabled])

Returns HTML for a button with a description next to it, and perhaps other
inputs. The parameters are :

=item script - CGI script that this button submits to, like start.cgi.

=item button-label - Text to appear on the button.

=item description - Text to appear next to the button, describing in more detail what it does.

=item hiddens - HTML for hidden fields to include in the form this function generates.

=item after-submit - HTML for text or inputs to appear after the submit button.

=item before-submit - HTML for text or inputs to appear before the submit button.

=item postmethod - Defines the method used to submit the form. Defaults to 'post'.

=item single-cell - If set to 1, omits the description cell and spans the button cell across both columns.

=item disabled - If set to 1, disables the submit button.

=cut
sub ui_buttons_row
{
return &theme_ui_buttons_row(@_) if (defined(&theme_ui_buttons_row));
my ($script, $label, $desc, $hiddens, $after, $before, $postmethod,
    $singlecell, $disabled) = @_;
$postmethod ||= 'post';
if (ref($hiddens)) {
	$hiddens = join("\n", map { &ui_hidden(@$_) } @$hiddens);
	}

# A form cannot wrap table rows, so each row is a full-width cell holding
# the form, which wraps a table of its own
return "<tr class='ui_buttons_form_row'><td colspan='2' style='padding:0'>\n".
       "<form action='$script' class='ui_buttons_form' method='$postmethod'>\n".
       $hiddens.
       "<table width='100%' cellspacing='0'>\n".
       "<tr class='ui_buttons_row".($disabled ? " disabled" : "")."'> ".
       "<td nowrap".($singlecell ? " colspan='2'" : " width='20%'").
       " valign='top' class='ui_buttons_label'>".
       ($before ? $before." " : "").
       &ui_submit($label, '', $disabled).
       ($after ? " ".$after : "")."</td>\n".
       ($singlecell ? "" :
        "<td width='80%' valign='top' class='ui_buttons_value'>".
        $desc."</td>\n").
       "</tr>\n".
       "</table>\n".
       "</form>\n".
       "</td></tr>\n";
}

=head2 ui_buttons_hr([title])

Returns HTML for a separator row, for use inside a ui_buttons_start block.

=cut
sub ui_buttons_hr
{
my ($title) = @_;
return &theme_ui_buttons_hr(@_) if (defined(&theme_ui_buttons_hr));
if ($title) {
	return "<tr class='ui_buttons_hr'><td colspan='2'><table cellpadding='0' cellspacing='0' width='100%'><tr><td width='50%'><hr></td><td nowrap>$title</td><td width='50%'><hr></td></tr></table></td></tr>\n";
	}
else {
	return "<tr class='ui_buttons_hr'><td colspan='2'><hr></td></tr>\n";
	}
}

####################### header and footer functions

=head2 ui_post_header([subtext])

Returns HTML to appear directly after a standard header() call. This is never
called directly - instead, ui_print_header calls it. But it can be overridden
by themes.

=cut
sub ui_post_header
{
return &theme_ui_post_header(@_) if (defined(&theme_ui_post_header));
my ($text) = @_;
my $rv;
$rv .= "<div class='ui_post_header'>$text</div>\n" if (defined($text));
$rv .= "<p></p>" if (!defined($text));
return $rv;
}

=head2 ui_pre_footer

Returns HTML to appear directly before a standard footer() call. This is never
called directly - instead, ui_print_footer calls it. But it can be overridden
by themes.

=cut
sub ui_pre_footer
{
return &theme_ui_pre_footer(@_) if (defined(&theme_ui_pre_footer));
my $rv;
$rv .= "<p></p>\n";
return $rv;
}

=head2 ui_print_header(subtext, title, image, [help], [config], [nomodule], [nowebmin], [rightside], [head-stuff], [body-stuff], [below])

Print HTML for a header with the post-header line. The args are the same
as those passed to header(), defined in web-lib-funcs.pl, with the addition
of the subtext parameter :

=item subtext - Text to display below the title

=item title - The text to show at the top of the page

=item image - An image to show instead of the title text. This is typically left blank.

=item help - If set, this is the name of a help page that will be linked to in the title.

=item config - If set to 1, the title will contain a link to the module's config page.

=item nomodule - If set to 1, there will be no link in the title section to the module's index.

=item nowebmin - If set to 1, there will be no link in the title section to the Webmin index.

=item rightside - HTML to be shown on the right-hand side of the title. Can contain multiple lines, separated by <br>. Typically this is used for links to stop, start or restart servers.

=item head-stuff - HTML to be included in the <head> section of the page.

=item body-stuff - HTML attributes to be include in the <body> tag.

=item below - HTML to be displayed below the title. Typically this is used for application or server version information.

=cut
sub ui_print_header
{
&load_theme_library();
return &theme_ui_print_header(@_) if (defined(&theme_ui_print_header));
my ($text, @args) = @_;
if ($args[9] ne '') {
	# Text under the title, such as a version, gets an element of its own
	# so the stylesheet can make it smaller
	$args[9] = "<span class='ui_header_below'>$args[9]</span>";
	}
&header(@args);
print &ui_post_header($text);
}

=head2 ui_print_unbuffered_header(subtext, args...)

Like ui_print_header, but ensures that output for this page is not buffered
or contained in a table. This should be called by scripts that are producing
output while performing some long-running process.

=cut
sub ui_print_unbuffered_header
{
my @args = @_;
&load_theme_library();
return &theme_ui_print_unbuffered_header(@args)
	if (defined(&theme_ui_print_unbuffered_header));
$| = 1;
$theme_no_table = 1;
$args[9] .= " " if ($args[9]);
$args[9] .= " data-pagescroll=true";
&ui_print_header(@args);
}

=head2 ui_print_footer(args...)

Print HTML for a footer with the pre-footer line. Args are the same as those
passed to footer().

=cut
sub ui_print_footer
{
return &theme_ui_print_footer(@_) if (defined(&theme_ui_print_footer));
my @args = @_;
print &ui_pre_footer();
&footer(@args);
}

=head2 ui_config_link(text, &subs)

Returns HTML for a module config link. The first non-null sub will be
replaced with the appropriate URL for the module's config page.

=cut
sub ui_config_link
{
return &theme_ui_config_link(@_) if (defined(&theme_ui_config_link));
my ($text, $subs) = @_;
my $m = &get_module_name();
my @subs = map { $_ || "../config.cgi?$m" }
		  ($subs ? @$subs : ( undef ));
return "<p>".&text($text, @subs)."<p>\n";
}

=head2 ui_print_endpage(text)

Prints HTML for an error message followed by a page footer with a link to
/, then exits. Good for main page error messages.

=cut
sub ui_print_endpage
{
return &theme_ui_print_endpage(@_) if (defined(&theme_ui_print_endpage));
my ($text) = @_;
print $text,"<p class='ui_footer'>\n";
print "</p>\n";
&ui_print_footer("/", $text{'index'});
exit;
}

=head2 ui_subheading(text, ...)

Returns HTML for a section heading whose message is the given text strings.

=cut
sub ui_subheading
{
return &theme_ui_subheading(@_) if (defined(&theme_ui_subheading));
return "<h3 class='ui_subheading'>".join("", @_)."</h3>\n";
}

=head2 ui_links_row(&links)

Returns HTML for a row of links, like select all / invert selection / add..
Each element of the links array ref should be an HTML fragment like :

  <a href='user_form.cgi'>Create new user</a>

=cut
sub ui_links_row
{
return &theme_ui_links_row(@_) if (defined(&theme_ui_links_row));
my ($links) = @_;
# An empty list does not need a toolbar container.
return "" if (!$links || !@$links);
my @button_links = map {
	my $link = $_;
	# Drop the final period from the button without changing its source text.
	$link =~ s/(?<!\.)\.(?=(?:\s*<\/[^>]+>)*\s*<\/a>\s*$)//i;
	$link;
	} @$links;
return "<div class='ui_links_row'>".
       join(" <span class='ui_links_sep'>|</span> ", @button_links).
       "</div>\n";
}

########################### collapsible section / tab functions

=head2 ui_hidden_javascript

Returns <script> and <style> sections for hiding functions and CSS. For
internal use only.

=cut
sub ui_hidden_javascript
{
return &theme_ui_hidden_javascript(@_) if (defined(&theme_ui_hidden_javascript));
return <<EOF;
<style>
.opener_hidden { display: none; }
</style>
<script>
// hidden_opener(divid, openerid): Toggle a section and its arrow.
function hidden_opener(divid, openerid)
{
var divobj = document.getElementById(divid);
var openerobj = document.getElementById(openerid);
var shown = divobj.className == 'opener_shown';
divobj.className = shown ? 'opener_hidden' : 'opener_shown';
if (openerobj) {
  // Theme arrows follow the opener's CSS class.
  openerobj.className = shown ? 'opener_closed' : 'opener_open';
  // Core openers use an image instead of a CSS arrow.
  var img = openerobj.getElementsByTagName('img')[0];
  if (img) {
    img.src = '@{[&get_webprefix()]}/images/' + (shown ? 'closed.svg' : 'open.svg');
    }
  }
}

// Show a tab and hide the others
function select_tab(name, tabname, form)
{
var tabnames = document[name+'_tabnames'];
for(var i=0; i<tabnames.length; i++) {
  var tabobj = document.getElementById('tab_'+tabnames[i]);
  var divobj = document.getElementById('div_'+tabnames[i]);
  var selected = tabnames[i] == tabname;
  if (tabobj) {
    // Mark the tab itself
    tabobj.className = selected ? 'ui_tab ui_tab_selected' : 'ui_tab';
    }
  if (!divobj) {
    // A tab that is only a link has no body
    continue;
    }
  divobj.className = (selected ? 'opener_shown' : 'opener_hidden')+
		     ' ui_tabs_start';
  if (selected) {
    // Point the submit buttons of a nested form at it
    try {
	var nestedForm = divobj.querySelector("form[data-form-nested]");
	if (nestedForm) {
		var nestedFormId = nestedForm.getAttribute("data-form-nested"),
		formSubmitters = document
			.querySelectorAll(
				"[data-submit-nested='" + nestedFormId + "']");
		if (formSubmitters) {
			formSubmitters.forEach(function(submitter) {
				submitter.setAttribute(
					"form", nestedForm.getAttribute('id'));
			});
		}
	}
    } catch(e) {
	console.warn('Cannot set the related submitter ID of the nested form : ' + e);
    }
    }
  }
if (document.forms[0] && document.forms[0][name]) {
  // Remember the tab in the hidden field, so a submit returns to it
  document.forms[0][name].value = tabname;
  }
return false;
}
</script>
EOF
}

=head2 ui_hidden_start(title, name, status, thisurl)

Returns HTML for the start of a collapsible hidden section, such as for
advanced options. When clicked on, the section header will expand to display
whatever is between this function and ui_hidden_end. The parameters are :

=item title - Text for the start of this hidden section.

=item name - A unique name for this section.

=item status - 1 if it should be initially open, 0 if not.

=item thisurl - URL of the current page. This is used by themes on devices that don't support Javascript to implement the opening and closing.

=cut
sub ui_hidden_start
{
return &theme_ui_hidden_start(@_) if (defined(&theme_ui_hidden_start));
my ($title, $name, $status) = @_;
my $rv;
my $opened = $status ? " open" : "";
$rv .= "<details class='ui_hidden_start'$opened>";
$rv .= "<summary>$title</summary>\n";
return $rv;
}

=head2 ui_hidden_end(name)

Returns HTML for the end of a hidden section, started by ui_hidden_start.

=cut
sub ui_hidden_end
{
return &theme_ui_hidden_end(@_) if (defined(&theme_ui_hidden_end));
# Themes that override just the opener use the original div layout.
return "</div>\n" if (defined(&theme_ui_hidden_start));
return "</details>\n";
}

=head2 ui_hidden_table_row_start(title, name, status, thisurl)

Similar to ui_hidden_start, but for use within a table started with
ui_table_start. I recommend against using this where possible, as it can
be difficult for some themes to implement.

=cut
sub ui_hidden_table_row_start
{
return &theme_ui_hidden_table_row_start(@_)
	if (defined(&theme_ui_hidden_table_row_start));
my ($title, $name, $status, $url) = @_;
my ($rv, $rrv);
if (!$main::ui_hidden_start_donejs++) {
	$rv .= &ui_hidden_javascript();
	}
my $divid = "hiddendiv_$name";
my $openerid = "hiddenopener_$name";
my $defimg = $status ? "open" : "closed";
my $defclass = $status ? 'opener_shown' : 'opener_hidden';
if ($title) {
	$rrv .= "<a href=\"javascript:hidden_opener('$divid', '$openerid')\" id='$openerid'><img border=0 src='@{[&get_webprefix()]}/images/$defimg.svg'></a>\n";
	$rrv .= "<a href=\"javascript:hidden_opener('$divid', '$openerid')\">$title</a><br>\n";
	$rv .= &ui_table_row(undef, $rrv, $main::ui_table_cols);
	}
$rv .= "</table>\n";
$rv .= "<div class='$defclass' id='$divid'>\n";
$rv .= "<table width='100%'>\n";
return $rv;
}

=head2 ui_hidden_table_row_end(name)

Returns HTML to end a block started by ui_hidden_table_start.

=cut
sub ui_hidden_table_row_end
{
return &theme_ui_hidden_table_row_end(@_)
	if (defined(&theme_ui_hidden_table_row_end));
my ($name) = @_;
return "</table></div><table width='100%'>\n";
}

=head2 ui_hidden_table_start(heading, [tabletags], [cols], name, status, [&default-tds], [rightheading])

Returns HTML for the start of a form block into which labelled inputs can
be placed, which is collapsible by clicking on the header. Basically the same
as ui_table_start, and must contain HTML generated by ui_table_row.

The parameters are :

=item heading - Text to show at the top of the form.

=item tabletags - HTML attributes to put in the outer <table>, typically something like width=100%.

=item cols - Desired number of columns for labels and fields. Defaults to 4, but can be 2 for forms with lots of wide inputs.

=item name - A unique name for this table.

=item status - Set to 1 if initially open, 0 if initially closed.

=item default-tds - An optional array reference of HTML attributes for the <td> tags in each row of the table.

=item right-heading - HTML to appear in the heading, aligned to the right.

=cut
sub ui_hidden_table_start
{
return &theme_ui_hidden_table_start(@_) if (defined(&theme_ui_hidden_table_start));
my ($heading, $tabletags, $cols, $name, $status, $tds, $rightheading) = @_;
my $rv;
if (!$main::ui_hidden_start_donejs++) {
	$rv .= &ui_hidden_javascript();
	}
my $opened = $status ? " open" : "";
my $header = defined($heading) ? "<span>$heading</span>" : "";
my $rheader = defined($rightheading) ? "<span class='rightheading'>$rightheading</span>" : "";
if (!$main::WRAPPER_OPEN) { # If we're not already inside of a wrapper, wrap it
	$rv .= "<div>\n";
	}
$main::WRAPPER_OPEN++;
$rv .= "<details data-name='$name' class='ui_hidden_table_start'$opened $tabletags>";
$rv .= "<summary>$header $rheader</summary>\n";
$rv .= "<table width=100%>\n";
$main::ui_table_cols = $cols || 4;
$main::ui_table_pos = 0;
$main::ui_table_default_tds = $tds;
return $rv;
}

=head2 ui_hidden_table_end(name)

Returns HTML for the end of a form block with hiding, as started by
ui_hidden_table_start.

=cut
sub ui_hidden_table_end
{
return &theme_ui_hidden_table_end(@_) if (defined(&theme_ui_hidden_table_end));
# Match the original nested table when a theme supplies only the opener.
return "</table></div></td></tr></table>\n" if (defined(&theme_ui_hidden_table_start));
my $rv = "</table></details>\n";
if ( $main::WRAPPER_OPEN == 1 ) {
	$main::WRAPPER_OPEN--;
	$rv .= "</div>\n";
	}
elsif ($main::WRAPPER_OPEN) { $main::WRAPPER_OPEN--; }
return $rv;
}

=head2 ui_tabs_start(&tabs, name, selected, show-border)

Returns a row of tabs from which one can be selected, displaying HTML
associated with that tab. The parameters are :

=item tabs - An array reference of array refs, each of which contains the value and user-visible text for a tab.

=item name - Name of the HTML field into which the selected tab will be placed.

=item selected - Value for the tab selected by default.

=item show-border - Set to 1 if there should be a border around the contents of the tabs.

Example code :

  @tabs = ( [ 'list', 'List services' ],
            [ 'install', 'Install new service' ] );
  print ui_tabs_start(\@tabs, 'mode', 'list');

  print ui_tabs_start_tab('mode', 'list');
  generate_service_list();
  print ui_tabs_end_tab('mode', 'list');

  print ui_tabs_start_tab('mode', 'install');
  generate_install_form();
  print ui_tabs_end_tab('mode', 'install);

  print ui_tabs_end();

=cut
sub ui_tabs_start
{
return &theme_ui_tabs_start(@_) if (defined(&theme_ui_tabs_start));
my ($tabs, $name, $sel, $border) = @_;
my $rv;
if (!$main::ui_hidden_start_donejs++) {
	# The tab switching script is printed once per page
	$rv .= &ui_hidden_javascript();
	}

# List of tab names, used by select_tab to find the tabs and bodies
my $tabnames = &convert_to_json([map { $_->[0] } @$tabs]);
$rv .= "<script>\n";
$rv .= "document.${name}_tabnames = $tabnames;\n";
$rv .= "</script>\n";

# Output the tabs
$rv .= &ui_hidden($name, $sel)."\n";
$rv .= "<div class='ui_tabs' id='tabs_$name'>\n";
foreach my $t (@$tabs) {
	my $cls = $t->[0] eq $sel ? "ui_tab ui_tab_selected" : "ui_tab";
	my $href = $t->[2] ne '' ? $t->[2] : '#';
	$rv .= "<a id='tab_$t->[0]' class='$cls' href='$href' ".
	       "onClick='return select_tab(\"$name\", \"$t->[0]\")'>".
	       "$t->[1]</a>\n";
	}
$rv .= "</div>\n";

if ($border) {
	# All tab bodies are within a box
	$rv .= "<div class='ui_tabs_box'>\n";
	}
$main::ui_tabs_selected = $sel;
return $rv;
}

=head2 ui_tabs_end(show-border)

Returns HTML to end a block started by ui_tabs_start. The show-border parameter
must match the parameter with the same name in the start function.

=cut
sub ui_tabs_end
{
return &theme_ui_tabs_end(@_) if (defined(&theme_ui_tabs_end));
my ($border) = @_;
return $border ? "</div>\n" : "";
}

=head2 ui_tabs_start_tab(name, tab)

Must be called before outputting the HTML for the named tab, and returns HTML
for the required <div> block.

=cut
sub ui_tabs_start_tab
{
return &theme_ui_tabs_start_tab(@_) if (defined(&theme_ui_tabs_start_tab));
my ($name, $tab) = @_;
my $defclass = $tab eq $main::ui_tabs_selected ?
			'opener_shown' : 'opener_hidden';
my $rv = "<div id='div_$tab' class='$defclass ui_tabs_start'>\n";
return $rv;
}

=head2 ui_tabs_start_tabletab(name, tab)

Behaves like ui_tabs_start_tab, but for use within a ui_table_start block.
I recommend against using this where possible, as it is difficult for themes
to implement.

=cut
sub ui_tabs_start_tabletab
{
return &theme_ui_tabs_start_tabletab(@_)
	if (defined(&theme_ui_tabs_start_tabletab));
my $div = &ui_tabs_start_tab(@_);
return "</table>\n".$div."<table width='100%'>\n";
}

=head2 ui_tabs_end_tab

Returns HTML for the end of a block started by ui_tabs_start_tab.

=cut
sub ui_tabs_end_tab
{
return &theme_ui_tabs_end_tab(@_) if (defined(&theme_ui_tabs_end_tab));
return "</div>\n";
}

=head2 ui_tabs_end_tabletab

Returns HTML for the end of a block started by ui_tabs_start_tabletab.

=cut
sub ui_tabs_end_tabletab
{
return &theme_ui_tabs_end_tabletab(@_)
	if (defined(&theme_ui_tabs_end_tabletab));
return "</table></div><table width='100%'>\n";
}

=head2 ui_max_text_width(width, [text-area?])

Returns a new width for a text field, based on theme settings. For internal
use only.

=cut
sub ui_max_text_width
{
my ($w, $ta) = @_;
my $max = $ta ? $tconfig{'maxareawidth'} : $tconfig{'maxboxwidth'};
return $max && $w > $max ? $max : $w;
}

####################### radio hidden functions

=head2 ui_radio_selector(&opts, name, selected, [dropdown-mode])

Returns HTML for a set of radio buttons, each of which shows a different
block of HTML when selected. The parameters are :

=item opts - An array ref to arrays containing [ value, label, html ]

=item name - HTML name for the radio buttons

=item selected - Value for the initially selected button.

=item dropdown - Use a <select> dropdown menu instead of radio buttons

=cut
sub ui_radio_selector
{
return &theme_ui_radio_selector(@_) if (defined(&theme_ui_radio_selector));
my ($opts, $name, $sel, $dropdown) = @_;
my $rv;
if (!$main::ui_radio_selector_donejs++) {
	$rv .= &ui_radio_selector_javascript();
	}
my $optnames =
	"[".join(",", map { "\"".&html_escape($_->[0])."\"" } @$opts)."]";
if ($dropdown) {
	$rv .= &ui_select($name, $sel,
		[ map { [ $_->[0], $_->[1] ] } @$opts ],
		1, 0, 0, 0,
		"onChange='selector_show(\"$name\", $name.value, $optnames)'");
	}
else {
	foreach my $o (@$opts) {
		$rv .= &ui_oneradio($name, $o->[0], $o->[1], $sel eq $o->[0],
		    "onClick='selector_show(\"$name\", \"$o->[0]\", $optnames)'");
		}
	}
$rv .= "<br>\n";
foreach my $o (@$opts) {
	my $cls = $o->[0] eq $sel ? "selector_shown" : "selector_hidden";
	$rv .= "<div id='sel_${name}_$o->[0]' class='$cls'>".$o->[2]."</div>\n";
	}
return $rv;
}

sub ui_radio_selector_javascript
{
return <<EOF;
<style type='text/css'>
.selector_shown {display:inline}
.selector_hidden {display:none}
</style>
<script type='text/javascript'>
function selector_show(name, value, values)
{
for(var i=0; i<values.length; i++) {
	var divobj = document.getElementById('sel_'+name+'_'+values[i]);
	divobj.className = value == values[i] ? 'selector_shown'
					      : 'selector_hidden';
	}
}
</script>
EOF
}

=head2 ui_switch_theme_javascript()

The subroutine is designed to load JavaScript
for switching themes using hotkeys.

Hotkeys are:
	To activate theme switch mode:
	Use: `Ctrl+Alt+T` (or `Control+Option+T` on Mac).

	Immediately after, within 1 second, select your desired theme by pressing:
	- `Shift + A`: Authentic theme
	- `Shift + G`: Gray theme
	- `Shift + L`: Legacy theme.

=cut

sub ui_switch_theme_javascript
{
return &theme_ui_switch_theme_javascript(@_) if (defined(&theme_ui_switch_theme_javascript));
my $webprefix = &get_webprefix();
my $switch_script .= <<EOF;
<script type="text/javascript">
(function () {
    let firstCombinationPressed = false;
    document.addEventListener("keydown", function (event) {
        // Check for Ctrl+Alt+T or Control+Option+T
        if (event.ctrlKey && event.altKey && event.keyCode === 84) {
            firstCombinationPressed = true;

            // Set a timeout to reset the state after a short period (e.g., 1 seconds)
            setTimeout(() => {
                firstCombinationPressed = false;
            }, 1000);
        }
        if (firstCombinationPressed && event.shiftKey &&
            (event.keyCode === 65 ||
             event.keyCode === 70 || event.keyCode === 71 ||
             event.keyCode === 76)) {
            const theme =
                // Shift + A : Authentic theme
                event.keyCode === 65 ? 1 :
                // Shift + F / Shift + G : Framed theme / Gray theme
                (event.keyCode === 70 || event.keyCode === 71) ? 2 :
                // Shift + L : Legacy theme
                event.keyCode === 76 ? 3 : null;
            firstCombinationPressed = false;
            try {
                top.document.documentElement.style.filter = 'grayscale(100%) blur(0.5px) brightness(0.75) opacity(0.5)';
                top.document.documentElement.style.cursor = 'wait';
                top.document.documentElement.style.pointerEvents = 'none';
            } catch (error) {}
            top.location.href = "$webprefix/switch_theme.cgi?theme=" + theme + "";
        }
    });
})();
document.currentScript.remove();
</script>
EOF
return $switch_script;
}

####################### grid layout functions

=head2 ui_grid_table(&elements, columns, [width-percent], [&tds], [tabletags], [title])

Given a list of HTML elements, formats them into a table with the given
number of columns. However, themes are free to override this to use fewer
columns where space is limited. Parameters are :

=item elements - An array reference of table elements, each of which can be any HTML you like.

=item columns - Desired number of columns in the grid.

=item width-percent - Optional desired width as a percentage.

=item tds - Array ref of HTML attributes for <td> tags in the tables.

=item tabletags - HTML attributes for the <table> tag.

=item title - Optional title to add to the top of the grid.

=cut
sub ui_grid_table
{
return &theme_ui_grid_table(@_) if (defined(&theme_ui_grid_table));
my ($elements, $cols, $width, $tds, $tabletags, $title) = @_;
return "" if (!@$elements);
my $rv = "<table class='ui_grid_table'".
	    ($width ? " width='$width%'" : "").
	    ($tabletags ? " ".$tabletags : "").
	    ">\n";
my $i;
for($i=0; $i<@$elements; $i++) {
	$rv .= "<tr class='ui_grid_row'>" if ($i%$cols == 0);
	$rv .= "<td ".$tds->[$i%$cols]." valign='top' class='ui_grid_cell'>".
	       $elements->[$i]."</td>\n";
	$rv .= "</tr>" if ($i%$cols == $cols-1);
	}
if ($i%$cols) {
	while($i%$cols) {
		$rv .= "<td ".$tds->[$i%$cols]." class='ui_grid_cell'>".
		       "<br></td>\n";
		$i++;
		}
	$rv .= "</tr>\n";
	}
$rv .= "</table>\n";
if (defined($title)) {
	$rv = "<table class='ui_table border' ".
	      ($width ? " width=$width%" : "").">\n".
	      ($title ? "<tr".($tb ? " ".$tb : "")."><td><b>$title</b></td></tr>\n" : "").
              "<tr".($cb ? " ".$cb : "")."><td>$rv</td></tr>\n".
	      "</table>";
	}
return $rv;
}

=head2 ui_radio_table(name, selected, &rows, [no-bold])

Returns HTML for a table of radio buttons, each of which has a label and
some associated inputs to the right. The parameters are :

=item name - Unique name for this table, which is also the radio buttons' name.

=item selected - Value for the initially selected radio button.

=item rows - Array ref of array refs, one per button. The elements of each are the value for this option, a label, and option additional HTML to appear next to it.

=item no-bold - When set to 1, labels in the table will not be bolded

=cut
sub ui_radio_table
{
return &theme_ui_radio_table(@_) if (defined(&theme_ui_radio_table));
my ($name, $sel, $rows, $nobold) = @_;
return "" if (!@$rows);
my $rv = "<table class='ui_radio_table'>\n";
foreach my $r (@$rows) {
	$rv .= "<tr>\n";
	$rv .= "<td valign='top'".(defined($r->[2]) ? "" : " colspan='2'").">".
	       ($nobold ? "" : "<b>").
	       &ui_oneradio($name, $r->[0], $r->[1], $r->[0] eq $sel, $r->[3]).
	       ($nobold ? "" : "</b>").
	       "</td>\n";
	if (defined($r->[2])) {
		$rv .= "<td valign='top'>".$r->[2]."</td>\n";
		}
	$rv .= "</tr>\n";
	}
$rv .= "</table>\n";
return $rv;
}

=head2 ui_up_down_arrows(uplink, downlink, up-show, down-show)

Returns HTML for moving some objects in a table up or down. The parameters are :

=item uplink - URL for the up-arrow link.

=item downlink - URL for the down-arrow link.

=item up-show - Set to 1 if the up-arrow should be shown, 0 if not.

=item down-show - Set to 1 if the down-arrow should be shown, 0 if not.

=item up-icon - Optional path to icon for up link

=item down-icon - Optional path to icon for down link

=cut
sub ui_up_down_arrows
{
return &theme_ui_up_down_arrows(@_) if (defined(&theme_ui_up_down_arrows));
my ($uplink, $downlink, $upshow, $downshow, $upicon, $downicon) = @_;
my $mover;
my $imgdir = "@{[&get_webprefix()]}/images";
$upicon ||= "$imgdir/shared/move-up.svg";
$downicon ||= "$imgdir/shared/move-down.svg";
if ($downshow) {
	$mover .= "<a class='ui_up_down_arrows_down' href='$downlink'>".
	  "<img class='ui_up_down_arrows_down' src='$downicon' border='0'></a>";
	}
else {
	$mover .= &ui_gap(20, 16, 'ui_up_down_arrows_gap');
	}
if ($upshow) {
	$mover .= "<a class='ui_up_down_arrows_up' href='$uplink'>".
	  "<img class='ui_up_down_arrows_up' src='$upicon' border='0'></a>";
	}
else {
	$mover .= &ui_gap(20, 16, 'ui_up_down_arrows_gap');
	}
return $mover;
}

=head2 ui_hr

Returns a horizontal row tag, typically just an <hr>

=item tags - Additional HTML attributes for the <hr> tag.

=cut
sub ui_hr
{
return &theme_ui_hr(@_) if (defined(&theme_ui_hr));
my ($tags) = @_;
return "<hr class='ui_hr'".($tags ? " ".$tags : "").">\n";
}

=head2 ui_nav_link(direction, url, disabled)

Returns an arrow icon linking to the provided url.

=cut
sub ui_nav_link
{
return &theme_ui_nav_link(@_) if (defined(&theme_ui_nav_link));
my ($direction, $url, $disabled) = @_;
my $alt = $direction eq "left" ? '<-' : '->';
if ($disabled) {
	return "<img class='ui_nav_link' alt=\"$alt\" align=\"middle\""
	     . "src=\"@{[&get_webprefix()]}/images/$direction-grey.svg\">\n";
	}
else {
	return "<a class='ui_nav_link' href=\"$url\"><img class='ui_nav_link' alt=\"$alt\" align=\"middle\""
	     . "src=\"@{[&get_webprefix()]}/images/$direction.svg\"></a>\n";
	}
}

=head2 ui_confirmation_form(cgi, message, &hiddens, [&buttons], [otherinputs], [extra-warning])

Returns HTML for a form asking for confirmation before performing some
action, such as deleting a user. The parameters are :

=item cgi - Script to which the confirmation form submits, like delete.cgi.

=item message - Warning message for the user to see.

=item hiddens - Array ref of two-element array refs, containing hidden form field names and values.

=item buttons - Array ref of two-element array refs, containing form button names and labels.

=item otheirinputs - HTML for extra inputs to include in their form.

=item extra-warning - An additional separate warning message to show.

=cut
sub ui_confirmation_form
{
my ($cgi, $message, $hiddens, $buttons, $others, $warning) = @_;
my $rv;
$rv .= "<center class='ui_confirmation'>\n";
$rv .= &ui_form_start($cgi, "post");
foreach my $h (@$hiddens) {
	$rv .= &ui_hidden(@$h);
	}
$rv .= "<b>$message</b><p>\n";
if ($warning) {
	$rv .= "<b><font color='#ff0000'>$warning</font></b><p>\n";
	}
if ($others) {
	$rv .= $others."<p>\n";
	}
$rv .= &ui_form_end($buttons);
$rv .= "</center>\n";
return $rv;
}

=head2 ui_text_color(text, type)

Returns HTML for a text string, with its color determined by $type.

=item text - contains any text string

=item type - returned text color

=cut

sub ui_text_color
{
my ($text, $type) = @_;
my ($color, $class_type);

if (defined (&theme_ui_text_color)) {
    return &theme_ui_text_color(@_);
    }
$class_type = $type eq "warn" ? "warning" : $type;
if ($type eq "success") { $color = "var(--text-color-success, #3c763d)"; }
elsif ($type eq "info") { $color = "var(--text-color-info, #31708f)"; }
elsif ($type eq "warn") { $color = "var(--text-color-warning, #8a6d3b)"; }
elsif ($type eq "danger") { $color = "var(--text-color-danger, #a94442)"; }
return "<span class=\"ui_text_color text_type_$type text-$class_type\" style=\"color: $color\">$text</span>";
}

=head2 ui_icons()

Returns a hash reference with two maps of SVG icon names. C<alert> maps alert
types and C<fa> maps Font Awesome classes.

=cut
sub ui_icons
{
return &theme_ui_icons(@_) if (defined(&theme_ui_icons));
return {
	'alert' => {
		'success' => 'check-circle',
		'info' => 'info-circle',
		'warning' => 'warning',
		'danger' => 'x-circle',
		'danger-fatal' => 'x-circle',
		},
	'fa' => {
		'fa-check-circle' => 'check-circle',
		'fa-check' => 'check',
		'fa-info-circle' => 'info-circle',
		'fa-question-circle' => 'question-circle',
		'fa-exclamation-triangle' => 'warning',
		'fa-warning' => 'warning',
		'fa-bolt' => 'x-circle',
		'fa-times-circle' => 'x-circle',
		'fa-clock' => 'clock',
		'fa-clock-o' => 'clock',
		'fa-hdd-o' => 'hard-drive',
		'fa-lock' => 'shield',
		'fa-shield' => 'shield',
		'fa-plug' => 'power',
		'fa-power-off' => 'power',
		'fa-download' => 'download',
		'fa-upload' => 'upload',
		'fa-refresh' => 'refresh',
		'fa-search' => 'search',
		'fa-server' => 'server',
		'fa-user' => 'user',
		'fa-trash' => 'trash',
		'fa-cog' => 'gear',
		'fa-globe' => 'globe',
		'fa-star' => 'star',
		'fa-play' => 'play',
		'fa-stop' => 'stop',
		'fa-terminal' => 'terminal',
		'fa-book' => 'book',
		'fa-filter' => 'filter',
		'fa-pencil' => 'edit',
		'fa-edit' => 'edit',
		'fa-external-link' => 'external',
		},
	};
}

# ui_alert_icon(type, [fa-classes])
# Returns the icon shown before a notice, from a Font Awesome class name
# when the theme has an equivalent, else from the notice type
sub ui_alert_icon
{
return &theme_ui_alert_icon(@_) if (defined(&theme_ui_alert_icon));
# Framed previously called theme_alert_icon directly.
return &theme_alert_icon(@_) if (defined(&theme_alert_icon));
my ($type, $fa) = @_;
my $icons = &ui_icons();
my $name;
if ($fa) {
	# Prefer the icon the module asked for, when the theme has it
	my ($known) = grep { $icons->{'fa'}->{$_} } split(/\s+/, $fa);
	$name = $icons->{'fa'}->{$known} if ($known);
	}
$name ||= $icons->{'alert'}->{$type} || 'info-circle';
return "<span class='ui_alert_icon'>".
       &ui_svg_icon($name, { 'size' => 18 })."</span>";
}

=head2 ui_alert_box(message, type, [style], [new-line], [title], [icon])

Returns an alert containing text or HTML, including forms. The type sets
the colour and default icon. Supported types are C<success>, C<info>, C<warn>,
C<warning>, C<danger> and C<danger-fatal>.

The optional style is inline CSS. Set new-line to 1 to put the message below
the title, if one is supplied. Alerts have no title by default.
The icon accepts Font Awesome classes and falls back to the type's icon
when none of the supplied classes match.

=cut

sub ui_alert_box
{
return &theme_ui_alert_box(@_) if (defined(&theme_ui_alert_box));
my ($msg, $class, $style, $new_line, $desc_to_title, $desc_icon) = @_;
my %types = ( 'success' => 'success', 'info' => 'info',
	      'warn' => 'warning', 'warning' => 'warning',
	      'danger' => 'danger', 'danger-fatal' => 'danger-fatal' );
my $type = $types{$class} || $types{'info'};
my $title = $desc_to_title // '';
my $lead = $title =~ /\S/ ?
	"<strong>$title</strong>".($new_line ? "<br>" : " ") : "";
if ($msg =~ s/^(.*?)<p>\s*(<form\b.*?<\/form>)/<span class='ui_alert_text'>$lead$1<\/span><span class='ui_alert_actions'>$2<\/span>/is) {
	# A form of buttons after the text
	}
elsif ($msg =~ s/(<form\b[^>]*>)(.*?)<p>\s*((?:<input\b[^>]*>\s*)+)(<\/form>)/$1<span class='ui_alert_text'>$lead$2<\/span><span class='ui_alert_actions'>$3<\/span>$4/is) {
	# Buttons after the text, inside its form
	}
elsif ($msg =~ s/(<form\b[^>]*>)(.*?)<p>\s*((?:<input\b[^>]*>\s*)*<table\b[^>]*class=['"]ui_form_end_buttons['"].*?<\/table>)\s*(<\/form>)/$1<span class='ui_alert_text'>$lead$2<\/span><span class='ui_alert_actions'>$3<\/span>$4/is) {
	# Buttons after the text, as a form end table inside its form
	}
else {
	# Plain message after the title
	$msg = $lead.$msg;
	}
return "<div class='ui_alert_box alert alert-$type'".
       ($style ? " style='".&quote_escape($style)."'" : "").">".
       &ui_alert_icon($type, $desc_icon).
       "<div class='ui_alert_body'>$msg</div></div>\n";
}

####################### javascript functions

=head2 js_disable_inputs(&disable-inputs, &enable-inputs, [tag])

Returns Javascript to disable some form elements and enable others. Mainly
for internal use.

=cut
sub js_disable_inputs
{
my $rv;
my $f;
foreach $f (@{$_[0]}) {
	$rv .= "e = form.elements[\"$f\"]; e.disabled = true; ";
	$rv .= "for(i=0; i<e.length; i++) { e[i].disabled = true; } ";
	}
foreach $f (@{$_[1]}) {
	$rv .= "e = form.elements[\"$f\"]; e.disabled = false; ";
	$rv .= "for(i=0; i<e.length; i++) { e[i].disabled = false; } ";
	}
foreach $f (@{$_[1]}) {
	if ($f =~ /^(.*)_def$/ && &indexof($1, @{$_[1]}) >= 0) {
		# When enabling both a _def field and its associated text field,
		# disable the text if the _def is set to 1
		my $tf = $1;
		$rv .= "e = form.elements[\"$f\"]; for(i=0; i<e.length; i++) { if (e[i].checked && e[i].value == \"1\") { form.elements[\"$tf\"].disabled = true } } ";
		}
	}
return $_[2] ? "$_[2]='$rv'" : $rv;
}

=head2 ui_page_flipper(message, [inputs, cgi], left-link, right-link, [far-left-link], [far-right-link], [below])

Returns HTML for moving left and right in some large list, such as an inbox
or database table. If only 5 parameters are given, no far links are included.
If any link is undef, that array will be greyed out. The parameters are :

=item message - Text or display between arrows.

=item inputs - Additional HTML inputs to show after message.

=item cgi - Optional CGI for form wrapping arrows to submit to.

=item left-link - Link for left-facing arrow.

=item right-link - Link for right-facing arrow.

=item far-left-link - Link for far left-facing arrow, optional.

=item far-right-link - Link for far right-facing arrow, optional.

=item below - HTML to display below the arrows.

=cut
sub ui_page_flipper
{
return &theme_ui_page_flipper(@_) if (defined(&theme_ui_page_flipper));
my ($msg, $inputs, $cgi, $left, $right, $farleft, $farright, $below) = @_;
my $rv = "<center class='ui_page_flipper'>";
$rv .= &ui_form_start($cgi) if ($cgi);

# Far left link, if needed
if (@_ > 5) {
	if ($farleft) {
		$rv .= "<a href='$farleft'>".
		       "<img src='@{[&get_webprefix()]}/images/first.svg' ".
		       "border='0' align='middle'></a>\n";
		}
	else {
		$rv .= "<img src='@{[&get_webprefix()]}/images/first-grey.svg' ".
		       "border='0' align='middle'></a>\n";
		}
	}

# Left link
if ($left) {
	$rv .= "<a href='$left'>".
	       "<img src=@{[&get_webprefix()]}/images/left.svg ".
	       "border='0' align='middle'></a>\n";
	}
else {
	$rv .= "<img src=@{[&get_webprefix()]}/images/left-grey.svg ".
	       "border='0' align='middle'></a>\n";
	}

# Message and inputs
$rv .= $msg;
$rv .= " ".$inputs if ($inputs);

# Right link
if ($right) {
	$rv .= "<a href='$right'>".
	       "<img src='@{[&get_webprefix()]}/images/right.svg' ".
	       "border='0' align='middle'></a>\n";
	}
else {
	$rv .= "<img src='@{[&get_webprefix()]}/images/right-grey.svg' ".
	       "border='0' align='middle'></a>\n";
	}

# Far right link, if needed
if (@_ > 5) {
	if ($farright) {
		$rv .= "<a href='$farright'>".
		       "<img src='@{[&get_webprefix()]}/images/last.svg' ".
		       "border='0' align='middle'></a>\n";
		}
	else {
		$rv .= "<img src='@{[&get_webprefix()]}/images/last-grey.svg' ".
		       "border='0' align='middle'></a>\n";
		}
	}

$rv .= "<br>".$below if ($below);
$rv .= &ui_form_end() if ($cgi);
$rv .= "</center>\n";
return $rv;
}

=head2 js_checkbox_disable(name, &checked-disable, &checked-enable, [tag])

For internal use only.

=cut
sub js_checkbox_disable
{
my $rv;
my $f;
foreach $f (@{$_[1]}) {
	$rv .= "form.elements[\"$f\"].disabled = $_[0].checked; ";
	}
foreach $f (@{$_[2]}) {
	$rv .= "form.elements[\"$f\"].disabled = !$_[0].checked; ";
	}
return $_[3] ? "$_[3]='$rv'" : $rv;
}

=head2 ui_form_field_state_javascript(control-name, &active-values, &element-ids, &field-names, [&reset-values])

Returns a <script> block that keeps page elements and form fields in sync with
another form control. When the control's current value is one of active-values,
the element IDs are shown and field names are enabled. Otherwise the elements
are hidden, the fields are disabled, and any reset-values are applied.

=item control-name - Name of the controlling form field.

=item active-values - Array ref of values for which dependents are active.

=item element-ids - Array ref of element IDs to show or hide.

=item field-names - Array ref of form field names to enable or disable.

=item reset-values - Optional hash ref of field name to value to set when disabled.

=cut
sub ui_form_field_state_javascript
{
return &theme_ui_form_field_state_javascript(@_)
	if (defined(&theme_ui_form_field_state_javascript));
my ($control, $values, $ids, $fields, $resets) = @_;
$values ||= [ ];
$ids ||= [ ];
$fields ||= [ ];
$resets ||= { };
my $js_quote = sub {
	my ($str) = @_;
	return "'".&quote_javascript($str)."'";
	};
my $js_array = sub {
	my ($arr) = @_;
	return "[".join(",", map { &$js_quote($_) } @$arr)."]";
	};
my $js_hash = sub {
	my ($hash) = @_;
	return "{".
	       join(",", map { &$js_quote($_).":".&$js_quote($hash->{$_}) }
			 sort { $a cmp $b } keys %$hash).
	       "}";
	};
my $jcontrol = &$js_quote($control);
my $jvalues = &$js_array($values);
my $jids = &$js_array($ids);
my $jfields = &$js_array($fields);
my $jresets = &$js_hash($resets);
return <<EOF;
<script type='text/javascript'>
(function() {
	var controlName = $jcontrol,
	    activeValues = $jvalues,
	    elementIds = $jids,
	    fieldNames = $jfields,
	    resetValues = $jresets;

	function currentControlValue() {
		var controls = document.getElementsByName(controlName), i, c;
		for (i = 0; i < controls.length; i++) {
			c = controls[i];
			if (c.type == 'radio' || c.type == 'checkbox') {
				if (c.checked) {
					return c.value;
				}
			}
			else {
				return c.value;
			}
		}
		return null;
	}

	function hasActiveValue(value) {
		var i;
		for (i = 0; i < activeValues.length; i++) {
			if (String(activeValues[i]) == String(value)) {
				return true;
			}
		}
		return false;
	}

	function setFieldValue(field, value) {
		if (field.type == 'radio' || field.type == 'checkbox') {
			field.checked = String(field.value) == String(value);
		}
		else {
			field.value = value;
		}
	}

	function syncDependentFields() {
		var active = hasActiveValue(currentControlValue()), i, j, elem,
		    fields, field, name;
		for (i = 0; i < elementIds.length; i++) {
			elem = document.getElementById(elementIds[i]);
			if (elem) {
				elem.style.display = active ? '' : 'none';
			}
		}
		for (i = 0; i < fieldNames.length; i++) {
			name = fieldNames[i];
			fields = document.getElementsByName(name);
			for (j = 0; j < fields.length; j++) {
				field = fields[j];
				field.disabled = !active;
				if (!active &&
				    Object.prototype.hasOwnProperty.call(resetValues, name)) {
					setFieldValue(field, resetValues[name]);
				}
			}
		}
	}

	var controls = document.getElementsByName(controlName), i;
	for (i = 0; i < controls.length; i++) {
		controls[i].addEventListener('change', syncDependentFields);
		controls[i].addEventListener('input', syncDependentFields);
	}
	if (document.readyState == 'loading') {
		document.addEventListener('DOMContentLoaded', syncDependentFields);
	}
	else {
		syncDependentFields();
	}
})();
</script>
EOF
}

=head2 js_redirect(url, [window-object], [timeout])

Returns HTML to trigger a redirect to some URL.

=cut
sub js_redirect
{
my ($url, $window, $timeout) = @_;
if (defined(&theme_js_redirect)) {
	return &theme_js_redirect(@_);
	}
$window = $window && $window =~ /^[\w.]+$/ ? $window : "window";
$timeout = int($timeout);
if ($url =~ /^\//) {
	# If the URL is like /foo , add webprefix
	$url = &get_webprefix().$url;
	}
$url = &quote_escape($url);
# Prevent the URL from terminating or destabilising the enclosing
# script element. Escaping every "<" stops the HTML parser from ever
# seeing </script (which would close it) or <!-- (which would enter
# script-data-escaped state). < evaluates back to "<" in JS, so
# the redirect target is preserved.
$url =~ s|<|\\u003C|g;
return "<script type='text/javascript'>
		setTimeout(function(){
			${window}.location = '$url';
		}, $timeout);
	</script>";
}

=head2 ui_webmin_link(module, page)

Returns the URL for a link to this Webmin instance that can be used in an email

=cut
sub ui_webmin_link
{
my ($mod, $page) = @_;
if (defined(&theme_ui_webmin_link)) {
	return &theme_ui_webmin_link(@_);
	}
my %miniserv;
&get_miniserv_config(\%miniserv);
my $proto = $miniserv{'ssl'} ? 'https' : 'http';
my $port = $miniserv{'port'};
my $host = $ENV{'HTTP_HOST'} || &get_display_hostname();
if ($host =~ /^([a-zA-Z0-9\-\_\.]+):(\d+)$/) {
	$host = $1;
	$port = $2;
	}
my $rv = $proto."://$host:$port";
if ($mod) {
	$rv .= "/$mod";
	}
if ($page) {
	$rv .= "/$page";
	}
return $rv;
}

=head2 ui_line_break_double()

Create double line break, with accessible second break

=cut
sub ui_line_break_double
{
if (defined(&theme_ui_line_break_double)) {
	return &theme_ui_line_break_double(@_);
	}
return "<br><br data-x-br>\n";
}

=head2 ui_page_refresh()

Returns theme based JavaScript function to refresh current page

=cut
sub ui_page_refresh
{
if (defined(&theme_ui_page_refresh)) {
	return &theme_ui_page_refresh(@_);
	}
return "window.location.reload()";
}

=head2 ui_details(Config, Opened)

Creates a disclosure widget in which information is visible only when
the widget is toggled into an "open" state.

=cut
sub ui_details
{
my ($c, $o) = @_;
if (defined(&theme_ui_details)) {
	return &theme_ui_details(@_);
	}

my $rv;
if (!$c->{'html'}) {
	$c->{'title'} = &html_escape($c->{'title'}, 1);
	$c->{'content'} = &html_escape($c->{'content'}, 1);
	}
$c->{'class'} = " class=\"@{[&quote_escape($c->{'class'})]}\"" if($c->{'class'});
$o = ' open' if ($o);
$rv = "<details$c->{'class'}$o>";
$rv .= "<summary>$c->{'title'}</summary>";
$rv .= "<span>$c->{'content'}</span>";
$rv .= "</details>";
return $rv;
}

=head2 ui_div(data)

Returns passed HTML as div element

=cut
sub ui_div
{
return &theme_ui_div(@_) if (defined(&theme_ui_div));
my ($data) = @_;
return &ui_tag('div', $data, { 'class' => 'ui_div' });
}

=head2 ui_div_row(label, content)

Prints a row without using a table and
places label and content in a way
ui_table_row does

=cut
sub ui_div_row
{
if (defined(&theme_ui_div_row)) {
	return &theme_ui_div_row(@_);
	}
my ($label, $content) = @_;
return "<div class='ui_div_row'><span>$label</span><span>$content</span></div>\n";
}

=head2 ui_space(number)

Prints no breakable space number of given times

=cut
sub ui_space
{
if (defined(&theme_ui_space)) {
	return &theme_ui_space(@_);
	}
my ($number) = @_;
$number ||= 1;
return "<span class='ui_space'>".("&nbsp;" x $number)."</span>\n";
}

=head2 ui_newline(number)

Prints new lines given number of times

=cut
sub ui_newline
{
if (defined(&theme_ui_newline)) {
	return &theme_ui_newline(@_);
	}
my ($number) = @_;
$number ||= 1;
return "<span class='ui_newline'>".("<br>" x $number)."</span>\n";
}

=head2 ui_text_wrap(text)

Wraps any text into span tags

=cut
sub ui_text_wrap
{
if (defined(&theme_ui_text_wrap)) {
	return &theme_ui_text_wrap(@_);
	}
my ($text) = @_;
return "<span class='ui_text_wrap'>$text</span>\n";
}

=head2 ui_element_inline(text)

Wraps any text into span tags

=cut
sub ui_element_inline
{
if (defined(&theme_ui_element_inline)) {
	return &theme_ui_element_inline(@_);
	}
my ($element, $type) = @_;
return "<span data-element='$type' class='ui_element_inline'>$element</span>\n";
}

=head2 ui_paginations(&array, &opts)

Given an array reference, slice it and return hash
reference with pagination buttons, search form
and other elements to be inserted on the page 

=cut
sub ui_paginations
{
return &theme_ui_paginations(@_)
	if (defined(&theme_ui_paginations));

my ($arr, $opts) = @_;
my %rv;
my $id                   = $main::ui_paginations++;
my @arr                  = @{$arr};
my ($script_name)        = $0 =~ /([^\/]*\.cgi)$/;
my $top_offset_px        = int($opts->{'paginations'}->{'offset'}->{'top'}) || 105;
my $bottom_offset_px     = int($opts->{'paginations'}->{'offset'}->{'bottom'}) || 90;
my $row_size_px          = int($opts->{'paginations'}->{'offset'}->{'row'}) || 24;
my $items_per_page       = int($tconfig{'paginate'}) || int($opts->{"paginate${id}"}) || 20;
my $curent_page          = int($opts->{"page${id}"}) || 1;
my $search_term          = &un_urlize($opts->{"search${id}"});
my $pagination_target    = $opts->{'paginations'}->{'paginator'}->{'target'} || $script_name;
my $paginator_wrap_class = $opts->{'paginations'}->{'paginator'}->{'class'}->{'wrap'} || "ui_form_elements_wrapper_paginator";
my $link_page_cls        = $opts->{'paginations'}->{'paginator'}->{'class'}->{'links'} || 'ui_link_pagination';
my $link_search_cls      = $opts->{'paginations'}->{'paginator'}->{'class'}->{'textbox'} || 'ui_textbox_pagination';
my $text_showing_cls     = $opts->{'paginations'}->{'paginator'}->{'class'}->{'text'} || 'ui_showing_items';
my $search_target        = $opts->{'paginations'}->{'search'}->{'target'} || $script_name;
my $search_wrap_class    = $opts->{'paginations'}->{'search'}->{'class'}->{'wrap'} || "ui_form_elements_wrapper_search";
my $search_placeholder   = $opts->{'paginations'}->{'search'}->{'placeholder'} || $text{'ui_searchok'};
my $exported_form        = $opts->{'paginations'}->{'form'};
my $ui_column_colspan    = int($exported_form->{'colspan'} || 4);

# If we have a search string filter existing content
if (ref($arr) eq 'ARRAY' && $arr->[0]) {
    if ($search_term) {
        my @sarr;
          map {
            if (ref($_) eq 'ARRAY') {
                arr: for (my $i = 0; $i <= $#$_; $i++) {
                  push(@sarr, $_), last arr
                        if(index(lc($_->[$i]), lc($search_term)) != -1);
                  }
                }
            if (ref($_) eq 'HASH') {
                hash: foreach my $__ (values %{$_}) {
                  push(@sarr, $_), last hash
                        if(index(lc($__), lc($search_term)) != -1);
                  }
                }
          } @arr;
          @arr = @sarr;
        }

    # Can pagination be done automatically
    # depending on the client screen height?
    my $items_per_page_client = int($opts->{'client_height'} || get_http_cookie('client_height'));
    my $items_per_page =
        $tconfig{'paginate'} ?
          $items_per_page :
            (int($ENV{'HTTP_X_CLIENT_PAGINATE'}) ||
              ($items_per_page_client ?
                ((int(($items_per_page_client -
                    $top_offset_px - $bottom_offset_px) / $row_size_px))) : $items_per_page));
    # If caller wants specific pagination number,
    # e.g. a module config, use that instead
    if ($exported_form && $exported_form->{'paginate'}) {
        $items_per_page = $exported_form->{'paginate'};
        }

    # Sanity check for minimum items per page
   	if ($items_per_page <= 0) {
   		$items_per_page = 2;
   		}

    # Pagination
    my $totals_items_original = scalar(@arr);
    my $total_pages           = ceil(($totals_items_original) / $items_per_page);
    my $total_pages_length    = length($total_pages);

    # Dynamically parse external form elements into query string
    my $exported_form_query  = "";
    if ($exported_form) {
        foreach (keys %{$exported_form}) {
            $exported_form_query .= "$_=@{[&urlize($exported_form->{$_})]}&";
            }
        $exported_form_query =~ s/\&$//;
        }

    # Return pagination jumper only
    # if there is more than one page
    if ($total_pages > 1) {
        my $totals_items_spliced = $totals_items_original;
        my $start_page_with      = $curent_page * $items_per_page;
        $curent_page = $total_pages
            if ($curent_page > $total_pages);
        $curent_page = 1
            if ($curent_page <= 0);

        my $curent_page_prev   = $curent_page - 1;
        my $page_prev_disabled = $curent_page_prev <= 0 ? " disabled" : "";
        my $curent_page_next   = $curent_page + 1;
        my $page_next_disabled = $curent_page_next > $total_pages ? " disabled" : "";
        my $splice_start       = $items_per_page * $curent_page_prev;
        my $splice_end         = $items_per_page;
        @arr                   = splice(@arr, $splice_start, $splice_end);
        $totals_items_spliced  = scalar(@arr);

        #
        # Pagination jumper
        #
        my $paginator_id = 'paginator-form';
        my $paginator_data = "$paginator_id-data";

        # Paginator form
        $rv{'paginator'}->{'form'} =
          &ui_form_start($pagination_target, 'get', undef, "id='$paginator_id${id}'");
        $rv{'paginator'}->{'form'} .= &ui_form_end();

        # Paginator form data
        $rv{'paginator'}->{'form-data'} = &ui_hidden("search${id}", $search_term, "$paginator_id${id}")
            if ($search_term);
        $rv{'paginator'}->{'form-data'} .= &ui_hidden("paginate${id}", $items_per_page, "$paginator_id${id}");

        # Calculate showing start and range numbers
        my $current_showing_start =
          $curent_page == 1 ? 1 : int(($items_per_page * $curent_page + 1) - $items_per_page);
        my $current_showing_range =
          int($current_showing_start + $items_per_page > $totals_items_original ?
            $totals_items_original : $current_showing_start + $items_per_page - 1);

        # Showing items range selector text
        $rv{'paginator'}->{'form-data'} .=
          "<span class='@{[&quote_escape($text_showing_cls)]}-1'>@{[
              &text('paginator_showing_start', $current_showing_start,
                  $current_showing_range, $totals_items_original) ]} </span>";
        #
        # Arrow links
        #
        my $search_term_urlize      = &urlize($search_term);
        my $curent_page_prev_urlize = &urlize($curent_page_prev);
        my $curent_page_next_urlize = &urlize($curent_page_next);
        my $items_per_page_urlize   = &urlize($items_per_page);
        my $total_pages_html_escape = &html_escape($total_pages);

        # Arrow link left
        $rv{'paginator'}->{'form-data'} .=
          &ui_link("$pagination_target?page${id}=$curent_page_prev_urlize".
          	"&search${id}=$search_term_urlize&paginate${id}=$items_per_page_urlize".'&'."$exported_form_query",
              '<span>&nbsp;&#x23F4;&nbsp;</span>',
                "@{[&html_escape($link_page_cls)]} @{[&html_escape($link_page_cls)]}_left$page_prev_disabled",
                "data-formid='$id'");

        # Page number input selector
        $rv{'paginator'}->{'form-data'} .=
          &ui_textbox("page${id}", $curent_page, $total_pages_length, undef, $total_pages_length,
                      "data-class='@{[&quote_escape($link_search_cls)]}' form='$paginator_id${id}'");

        # Out of pages text
        $rv{'paginator'}->{'form-data'} .=
          " <span class='@{[&quote_escape($text_showing_cls)]}-2'>@{[&text('paginator_showing_end',
              $total_pages_html_escape)]}</span>";

        # Arrow link right
        $rv{'paginator'}->{'form-data'} .=
          &ui_link("$pagination_target?page${id}=$curent_page_next_urlize".
            "&search${id}=$search_term_urlize&paginate${id}=$items_per_page_urlize".'&'."$exported_form_query",
              '<span>&nbsp;&#x23F5;&nbsp;</span>',
                "@{[&html_escape($link_page_cls)]} @{[&html_escape($link_page_cls)]}_right$page_next_disabled",
                "data-formid='$id'");

        # Allow listing pages using "Alt + left/right" hotkeys
        if (!$ENV{'HTTP_X_CLIENT_PAGINATE_NO_SCRIPT'}) {
            $rv{'paginator'}->{'form-scripts'} .=
              "<script>\n".
              "  document.addEventListener('keydown', function(a) {\n".
              "      if (a.altKey) {\n".
              "          if (a.which === 37 || a.which === 39) {\n".
              "              let b = 'ui_link_pagination',\n".
              "                  f = 'data-formid=\"$id\"',\n".
              "                  d = 'disabled',\n".
              "                  l = document.querySelector('.' + b + '_left[' + f + ']:not(.' + d + ')'),\n".
              "                  r = document.querySelector('.' + b + '_right[' + f + ']:not(.' + d + ')');\n".
              "              if (a.which === 37 && l && l.checkVisibility()) {\n".
              "                  l.click();\n".
              "              } else if (a.which === 39 && r && r.checkVisibility()) {\n".
              "                  r.click();\n".
              "              }\n".
              "          }\n".
              "      }\n".
              "  });\n".
              "</script>";
            }

        # Dynamically adding external form elements
        if ($exported_form) {
            foreach (keys %{$exported_form}) {
                $rv{'paginator'}->{'form-data'} .=
                    &ui_hidden($_, $exported_form->{$_}, "$paginator_id${id}");
                }
            }
        $rv{'paginator'}->{'form-data'} =
          &ui_form_elements_wrapper($rv{'paginator'}->{'form-data'}, "$paginator_id${id}",
                                    &quote_escape($paginator_wrap_class))
        }
    #
    # Search form
    #
    if ($total_pages > 1 || $search_term) {
        my $search_id   = 'search-form';
        my $search_data = "$search_id-data";

        # Paginator search form
        $rv{'search'}->{'form'} = 
            &ui_form_start($search_target, 'get', undef, "id='$search_id${id}'");
        $rv{'search'}->{'form'} .= &ui_form_end();

        # Paginator search form data
        $rv{'search'}->{'form-data'} .= &ui_hidden("paginate${id}", $items_per_page, "$search_id${id}");
        $rv{'search'}->{'form-data'} .= &ui_hidden("page${id}", 1, "$search_id${id}");
        my $search_placeholder_length = length($search_term) || length($search_placeholder);
        $search_placeholder_length = $search_placeholder_length < 8 ? 8 : $search_placeholder_length;
        $search_placeholder_length = 24 if ($search_placeholder_length >= 24);
        
        # Search box
        $rv{'search'}->{'form-data'} .=
          &ui_textbox("search${id}", $search_term, $search_placeholder_length, undef, undef,
            "data-class='@{[&quote_escape($link_search_cls)]}_search' ".
            "placeholder='@{[&quote_escape($search_placeholder)]}' form='$search_id${id}'");
        
        # Search reset using JS
        $rv{'search'}->{'form-data'} .=
          &ui_reset('&#x26CC;', undef,
            "onclick='document.getElementById(\"$search_id${id}\").search${id}.value = \"\";".
            "document.getElementById(\"$search_id${id}\").submit()'");
        
        # Dynamically adding external form elements
        if ($exported_form) {
            foreach (keys %{$exported_form}) {
                $rv{'search'}->{'form-data'} .=
                    &ui_hidden($_, $exported_form->{$_}, "$search_id${id}");
                }
            }
        $rv{'search'}->{'form-data'} =
            &ui_form_elements_wrapper($rv{'search'}->{'form-data'},
                "$search_id${id}", &quote_escape($search_wrap_class));
        
        # Search no results
        $rv{'search'}->{'no-results'} =
          &ui_columns_row([&text('paginator_nosearchrs', &html_escape($search_term))],
                          ['colspan="'.$ui_column_colspan.'" align="center"']);
        }

        # Elements for the parent form, so after submission to
        # make sure that we return to the right paginated page
        $rv{'form'} = &ui_hidden("page${id}", $curent_page).
                      &ui_hidden("paginate${id}", $items_per_page).
                      &ui_hidden("search${id}", $search_term);
    }
@$arr = @arr;
return \%rv;
}

=head2 ui_hide_outside_of_viewport(elem)

Prints element if not in viewport. Useful
when printing top and bottom controls as
printing bottom controls only if it's not
in view already

=cut
sub ui_hide_outside_of_viewport
{
my ($elem_sel) = @_;
$elem_sel ||= "[data-outside-of-viewport]";
if (defined(&theme_ui_hide_outside_of_viewport)) {
	return &theme_ui_hide_outside_of_viewport(@_);
	}
return <<EOF;
<script type='text/javascript'>
 try {
     (function() {
        var elems = document.querySelectorAll('$elem_sel'),
            i;
        for (i = 0; i < elems.length; i++) {
          if (elems[i].offsetTop < window.innerHeight) {
              elems[i].style.display = "none";
          }
        }
    })();
  } catch (e) {};
</script>
EOF
}

=head2 ui_read_file_contents_limit(\%data)

Reads file content with options and
returns head and/or tail separated with
chomped message

=cut
sub ui_read_file_contents_limit
{
if (defined(&theme_ui_read_file_contents_limit)) {
	return &theme_ui_read_file_contents_limit(@_);
	}
my ($opts)  = @_;
my $binary  = -s $opts->{'file'} >= 128 && -B $opts->{'file'};
my $data = &read_file_contents_limit($opts->{'file'}, $opts->{'limit'}, $opts);
my $error = $data->{'error'};
if ($error) {
    return $error;
	}
my $nonulls = sub {
    $_[0] =~ s/[^[:print:]\n\r\t]/\ /g;
    return $_[0];
	};
my $head     = $data->{'head'};
my $tail     = $data->{'tail'};
my $chomped  = $data->{'chomped'};
my $fsize    = $data->{'size'};
my $flimit   = $data->{'limit'};
my $msg_type = !$head &&  $tail ? '_tail' :
                $head && !$tail ? '_head' : undef;
my $nlines   = $nslines = $nelines = "\n" x 10;
$nslines     = undef if (!$head);
$nelines     = undef if (!$tail);
my $chomped_msg;
$chomped_msg =
"${nslines}[--- @{[&text(\"file_truncated_message$msg_type\", 
                         &nice_size($flimit), 
                         &nice_size($chomped),
                         &nice_size($fsize))]} ---]$nelines"
  if ($chomped);

# Trim nulls
$head = &$nonulls($head)
  if ($binary && $head);
$tail = &$nonulls($tail)
  if ($binary && $tail);

# Return data
if ($head && $tail) {
    return $head . $chomped_msg . $tail;
	}
if ($tail) {
    return $chomped_msg . $tail;
	}
if ($head) {
    return $head . $chomped_msg;
	}
}

=head2 ui_note(text, [whitespace-count])

Returns a note as a small font size text

=cut
sub ui_note
{
return &theme_ui_note(@_) if (defined(&theme_ui_note));
my ($text, $whitespace) = @_;
$whitespace //= 2;
my $whitespace_str = "&nbsp;" x $whitespace;
# Written as an entity, not a literal character, so the icon survives
# whether the page is handled as bytes or as decoded text
return "<font class='ui_note' style='font-size:92%;opacity:0.66'>".
	"${whitespace_str}&#9432;&nbsp;&nbsp;$text".
	"</font>";
}

=head2 ui_brh()

Returns a break line with ability to style height

=cut
sub ui_brh
{
return &theme_ui_brh() if (defined(&theme_ui_brh));
return "<br data-x-br>\n";
}

# ui_tag_start(tag, [attrs])
# Function to create an opening HTML tag with optional attributes.
# Attributes are passed as a hash reference and its values are quote escaped.
sub ui_tag_start
{
return theme_ui_tag_start(@_) if (defined(&theme_ui_tag_start));
my ($tag, $attrs) = @_;

# Ensure every tag gets a proper marker class
$attrs ||= {};
$attrs->{'class'} = defined($attrs->{class})
	? "ui--$tag $attrs->{class}"
	: "ui--$tag";

# Start building tag
my $rv = "<$tag";

# Add attributes if provided
if ($attrs && ref($attrs) eq 'HASH') {
	foreach my $key (keys %$attrs) {
		my $value = $attrs->{$key};
		if (defined($value)) {
			$value = &quote_escape($value, '"');
			$value =~ tr/\n\t//d;
			$value =~ s/\s+/ /g;
			$rv .= " $key=\"$value\"" ;
			}
		elsif ($key) {
			$rv .= " $key";
			}
		}
	}

# Close the opening tag
$rv .= ">";

# Handle special case for <html> tag
$rv = "<!DOCTYPE html>\n$rv" if ($tag eq 'html');

return $rv;
}

# ui_tag_content(content)
# Function to handle the content of an HTML tag.
sub ui_tag_content
{
return theme_ui_tag_content(@_) if (defined(&theme_ui_tag_content));
my ($content) = @_;
my $rv;
$rv = $content if (defined($content));
return $rv;
}

# ui_tag_is_inline(tag)
# Returns 1 if the tag is a text-level element such as tt, b or span. These
# must not be followed by a newline, because browsers render it as a visible
# space before any punctuation or text that follows the tag. Form controls
# and replaced elements such as label, button, select and svg are not listed,
# so the newline after them still separates them from adjacent content.
sub ui_tag_is_inline
{
return theme_ui_tag_is_inline(@_) if (defined(&theme_ui_tag_is_inline));
my ($tag) = @_;
my %inline_tags = map { $_ => 1 }
	qw(
		a abbr acronym b bdi bdo big cite code data del dfn em font
		i ins kbd mark nobr q rp rt ruby s samp small span strike
		strong sub sup time tt u var
	);
return exists($inline_tags{lc($tag // '')}) ? 1 : 0;
}

# ui_tag_is_void(tag)
# Returns 1 if the tag has no content and therefore no closing tag, such as
# br, img or input.
sub ui_tag_is_void
{
return theme_ui_tag_is_void(@_) if (defined(&theme_ui_tag_is_void));
my ($tag) = @_;
my %void_tags = map { $_ => 1 }
	qw(
		area base br col embed hr img input link
		meta param source track wbr
	);
return exists($void_tags{lc($tag // '')}) ? 1 : 0;
}

# ui_tag_end(tag)
# Function to create a closing HTML tag. Block tags end with a newline so the
# generated page stays readable. Inline tags end without one, because that
# whitespace would be rendered as a space after the tag.
sub ui_tag_end
{
return theme_ui_tag_end(@_) if (defined(&theme_ui_tag_end));
my ($tag) = @_;
return "</$tag>".(ui_tag_is_inline($tag) ? "" : "\n");
}

# ui_tag(tag, [content], [attrs])
# Function to create a complete HTML tag with optional content and attributes.
sub ui_tag
{
return theme_ui_tag(@_) if (defined(&theme_ui_tag));
my ($tag, $content, $attrs) = @_;
my $rv = ui_tag_start($tag, $attrs);
$rv .= ui_tag_content($content) if (defined($content));
$rv .= ui_tag_end($tag) if (!ui_tag_is_void($tag));
return $rv;
}

# ui_alert(content, type, [icon], [attrs])
# Generates an HTML alert with the specified content, type, and optional icon
# and attributes.
#
# Parameters:
#   content - The main message/body of the alert
#   type    - Alert style: "success", "info", "warning", "danger", "danger-fatal"
#   icon    - Optional. Controls icon and title display:
#             - If undefined: uses the default icon without a title
#             - If string: uses as icon class without a title
#             - If array ref [icon, title, no_break]:
#               - icon: Icon class
#               - title: Optional custom title
#               - no_break: If 1, no line break after title (space instead)
#   attrs   - Optional hash ref of additional HTML attributes for the alert div
#
# Examples:
#   ui_alert("Operation completed", "success");
#   ui_alert("Access denied", "danger", "fa-lock");
#   ui_alert("Settings changed", "info", ["fa-info-circle", "", 1]);
#   ui_alert("Server offline", "warning", undef, {id => "server-status"});
sub ui_alert
{
return theme_ui_alert(@_) if (defined(&theme_ui_alert));
my ($content, $type, $icon, $attrs) = @_;

# Default alert type
$type ||= 'info';

# Default icons based on type
my %type_defaults = (
	'success' => {
		'icon' => 'fa-check-circle'
	},
	'info' => {
		'icon' => 'fa-info-circle'
	},
	'warning' => {
		'icon' => 'fa-exclamation-triangle'
	},
	'danger' => {
		'icon' => 'fa-bolt'
	},
	'danger-fatal' => {
		'icon' => 'fa-exclamation-triangle'
	}
);

my $use_icon = '';
my $use_title = '';
my $use_br = 1;  # Default to using line break

# Process icon parameter
if (!defined($icon)) {
	# Use defaults based on type
	if ($type_defaults{$type}) {
		$use_icon = $type_defaults{$type}{'icon'};
		}
	}
elsif (ref($icon)) {
	# Array format [icon_class, title, no_br]
	if (defined($icon->[0])) {
		$use_icon = $icon->[0];
		}
	else {
		$use_icon = $type_defaults{$type}{'icon'};
		}

	# Use a title only when supplied
	if (defined($icon->[1])) {
		$use_title = $icon->[1];
		}

	# Line break flag: 1 = no break, anything else = break
	$use_br = $icon->[2] ? 0 : 1 if (defined($icon->[2]));
	}
else {
	# String format: just the icon class
	$use_icon = $icon;
	}

# Prepare attributes for the alert div
my $all_attrs = $attrs || {};

# Add alert class
my $class = 'alert';
$class .= ' alert-'.$type if ($type);

$all_attrs->{'class'} = $all_attrs->{'class'}
	? "$class $all_attrs->{'class'}"
	:  $class;

# Build alert
my $rv = '';

# Start alert container
$rv .= ui_tag_start('div', $all_attrs);

# Add icon and title if either is available
if ($use_icon || $use_title) {
	# Add icon if available
	if ($use_icon) {
		$rv .= ui_tag('i', undef, { 'class' => "fa fa-fw $use_icon" });
		$rv .= ' ';
		}

	# Add title if available
	if ($use_title) {
		$rv .= ui_tag('strong', $use_title);
		}

	# Put the message below an explicit title when requested
	if ($use_title && $use_br) {
		$rv .= '<br>';
		}
	else {
		$rv .= ' ';
		}
	$rv .= "\n";
	}

# Add main content
$rv .= ui_tag_content(ui_tag('span', $content));

# Close alert container
$rv .= ui_tag_end('div');

return $rv;
}

# ui_button_icon(text, icon, [attrs])
# Creates a button with an icon and text
# Parameters:
#   text    - The text/label for the button
#   icon    - Icon class
#   attrs   - Optional hash ref of additional HTML attributes
#
# Examples:
#   ui_button_icon("Save", "save", {class => "primary"})
#   ui_button_icon("Delete", "trash", {type => "submit", name => "delete"})
sub ui_button_icon
{
return theme_ui_button_icon(@_) if (defined(&theme_ui_button_icon));
my ($text, $icon, $attrs) = @_;

# Default to button type if not specified
my $all_attrs = $attrs || {};
$all_attrs->{'type'} ||= 'button';

# Button class
my $btn_cls = $all_attrs->{'class'};
$all_attrs->{'class'} = "btn " . ($btn_cls 
	? ($btn_cls =~ /^btn-/ ? $btn_cls
	: "btn-$btn_cls") : 'btn-default');

# Build the button
my $rv = ui_tag_start('button', $all_attrs);

# Add icon if specified
if ($icon) {
	my $icon_class = "";

	# Check if icon specifies a specific bundle (fa2)
	if ($icon =~ /^fa2-/) {
		$icon_class = "fa2 $icon";
		}
	# Check if it already has fa- prefix
	elsif ($icon =~ /^fa-/) {
		$icon_class = "fa $icon";
		}
	# Otherwise add the default fa- prefix
	else {
		$icon_class = "fa fa-$icon";
		}
	$rv .= ui_tag('i', undef, {'class' => $icon_class});
	$rv .= "&nbsp;&nbsp;";
	}

# Add text
$rv .= ui_tag_content($text) if defined($text);

# Close the button
$rv .= ui_tag_end('button');

return $rv;
}

# ui_link_icon(href, text, [icon], [attrs])
# Creates a link with an icon and text
# Parameters:
#   href    - The URL for the link
#   text    - The text/label for the link
#   icon    - Icon class
#   attrs   - Optional hash ref of additional HTML attributes
#
# Examples:
#   ui_link_icon("view.cgi?id=1", "View Details", "eye", {class => "primary"})
#   ui_link_icon("docs.html", "Documentation", "book", {target => "_blank"})
sub ui_link_icon
{
return theme_ui_link_icon(@_) if (defined(&theme_ui_link_icon));
my ($href, $text, $icon, $attrs) = @_;

# Create attribute hash and set href
my $all_attrs = $attrs || {};
$all_attrs->{'href'} = $href if (defined($href));

# Button class
my $btn_cls = $all_attrs->{'class'};
$all_attrs->{'class'} = "btn " . ($btn_cls 
	? ($btn_cls =~ /^btn-/ ? $btn_cls
	: "btn-$btn_cls") : 'btn-default');

# Build the link
my $rv = ui_tag_start('a', $all_attrs);

# Add icon if specified
if ($icon) {
	my $icon_class = "";

	# Check if icon specifies a specific bundle (fa2)
	if ($icon =~ /^fa2-/) {
		$icon_class = "fa2 $icon";
		}
	# Check if it already has fa- prefix
	elsif ($icon =~ /^fa-/) {
		$icon_class = "fa $icon";
		}
	# Otherwise add the default fa- prefix
	else {
		$icon_class = "fa fa-$icon";
		}
	$rv .= ui_tag('i', undef, {'class' => $icon_class});
	$rv .= "&nbsp;&nbsp;";
	}

# Add text
$rv .= ui_tag_content($text) if (defined($text));

# Close the link
$rv .= ui_tag_end('a');

return $rv;
}

# ui_icon(icon, [attrs])
# Creates an icon element
# Parameters:
#   icon    - Icon class (with or without fa- prefix)
#   attrs   - Optional hash ref of additional HTML attributes
#
# Examples:
#   ui_icon("search")                  # Standard icon
#   ui_icon("fa2-warning")             # Extended icon set
sub ui_icon
{
return theme_ui_icon(@_) if (defined(&theme_ui_icon));
my ($icon, $attrs) = @_;

return "" if (!defined($icon)) || $icon eq '';

# Create attribute hash
my $all_attrs = $attrs || {};

# Process icon class
my $icon_class = "";

# Check if icon is in a specific bundle
if ($icon =~ /^fa2-/) {
	$icon_class = "fa2 $icon";
	}
elsif ($icon =~ /^fa-/) {
	$icon_class = "fa $icon";
	}
else {
	$icon_class = "fa fa-$icon";
	}

# Make icon always fixed width unless specified otherwise
$icon_class .= " fa-fw" if ($all_attrs->{'class'} !~ /fa-dw/);

# Add icon class to any existing classes
if ($all_attrs->{'class'}) {
	$all_attrs->{'class'} .= " $icon_class";
} else {
	$all_attrs->{'class'} = $icon_class;
	}

# Build the icon tag
return ui_tag('i', undef, $all_attrs);
}

# ui_br([attrs])
# Creates a line break element
sub ui_br
{
return theme_ui_br(@_) if (defined(&theme_ui_br));
my ($attrs) = @_;
return ui_tag('br', undef, $attrs);
}

# ui_p(content, [attrs])
# Creates a paragraph element with optional content
sub ui_p
{
return theme_ui_p(@_) if (defined(&theme_ui_p));
my ($content, $attrs) = @_;
return ui_tag('p', $content, $attrs);
}

=head2 ui_text_mask(text, [tag], [extra_class])

Returns an HTML string with the given text hidden inside a tag that only shows
on hover. If a second parameter is given, it is used as the outer tag that
triggers the hover (default is "td"). If a third parameter is provided,
it is added as an extra class to both the tag and its style.

=cut
sub ui_text_mask
{
return &theme_ui_text_mask(@_) if (defined(&theme_ui_text_mask));
my ($text, $tag, $extra_class) = @_;
my $class = 'hover-mask';
my $classcss = ".$class";
if ($extra_class) {
	$class .= " $extra_class";
	$classcss .= ".$extra_class";
	}
$tag ||= 'td';
my $style_content = <<"CSS";
x-ui-text-mask${classcss} {
	position: relative;
	display: inline-block;
	color: transparent;
	transition:color .25s ease;
}
x-ui-text-mask${classcss}::after{
	content: attr(data-mask);
	position: absolute;
	inset: 0;
	white-space: nowrap;
	color: var(--ui-password-mask-color, #000);
	pointer-events: none;
	transition: opacity .25s ease;
}
$tag:has(>*>x-ui-text-mask${classcss}):hover x-ui-text-mask${classcss},
$tag:has(>x-ui-text-mask${classcss}):hover x-ui-text-mask${classcss}{
	color: inherit;
}
$tag:has(>*>x-ui-text-mask${classcss}):hover x-ui-text-mask${classcss}::after,
$tag:has(>x-ui-text-mask${classcss}):hover x-ui-text-mask${classcss}::after{
	opacity: 0;
}
CSS
my $rv = '';
$rv .= &ui_tag('style', $style_content, { type => 'text/css' })
	if (!$main::ui_text_mask_donecss->{"$tag$class"}++);
$rv .= &ui_tag('x-ui-text-mask', $text,
	{ 'class' => $class, 'data-mask' => '••••••••' });
return $rv;
}

####################### widget functions

=head1 Widgets

The functions below add the UI elements that were missing from this
library — cards, layout grids, section titles, description lists, stat
tiles, badges, lists, activity feeds, empty states, progress bars,
segmented controls, stacked fields, drop-down menus, dialogs, breadcrumbs
and page links — styled by the widget stylesheet
served from C<unauthenticated/css/ui-lib.css> with a small behavior
script in C<unauthenticated/js/ui-lib.js>.

They do not replace the existing functions. Inside a page area started by
ui_page_start, existing tabs, forms, tables and buttons retain their theme
styling. Modules keep using those functions and reach for the functions
below for the new kinds of content.

Example code :

 ui_print_header(undef, $text{'index_title'}, "");

 print ui_page_start({ 'desc' => $text{'index_desc'} });

 print ui_grid([
     ui_card({ 'title' => $text{'index_status'},
               'actions' => ui_badge($text{'index_running'}, 'success'),
               'body'  => ui_dl([
                   [ $text{'index_version'}, html_escape($version) ],
                   [ $text{'index_uptime'}, html_escape($uptime) ],
                   ]) }),
     ui_card({ 'title' => $text{'index_activity'},
               'body'  => ui_stats(\@stats) }),
     ]);

 print ui_page_end();
 ui_print_footer("/", $text{'index'});

Design principles :

=item * Options are named. Widget options are passed in a hash reference
after any positional content arguments, so new options can be added
without breaking callers.

=item * Functions return HTML strings, so widgets can be freely composed.

=item * Escaping is part of the contract. Text-valued options (C<title>,
C<desc>, C<label>, C<text>, C<help>, C<meta>, C<when>, C<value>) are
HTML-escaped by the library. HTML-valued options (C<body>, C<content>,
C<actions>, C<footer> and supported C<*_html> variants of text options) are
emitted as-is and are expected to be built from other ui functions.
Description-list values given in the array form are HTML for
composability.

=item * Layout is CSS, not markup. Widgets emit flat, semantic elements
built with ui_tag, carrying stable C<ui_*> classes, and the stylesheet
arranges them with grid and flexbox.

=item * Behavior is unobtrusive. Interactive elements carry C<data-ui-*>
attributes which ui-lib.js wires up with delegated event listeners, so no
inline event handlers are generated. A C<data-ui-confirm> attribute
passed in the tags of an existing button or link asks its question in a
dialog before the action runs; C<data-ui-confirm-title>,
C<data-ui-confirm-ok> and C<data-ui-confirm-state> set the heading, the
label of the confirming button and the color, which is danger for a
danger action button and warning otherwise. ui_search can filter table
rows or list entries client-side.

=item * Theming is a contract, not a rewrite. Colors and spacing
come from C<--ui-*> CSS custom properties which a theme can redefine on
C<.ui_page>, and every element keeps a stable class for deeper styling. A built-in
dark palette is available by setting C<data-ui-scheme> to C<dark> (or
C<auto> to follow the browser) on any ancestor element, or via the
scheme option of ui_page_start. A theme can still replace any function
by defining C<theme_ui_*>, but should rarely need to.

Widget states used throughout are C<success>, C<warning>, C<danger>,
C<info> and C<neutral>. The aliases C<ok>, C<warn>, C<error>, C<err>,
C<off>, C<secondary>, C<gray> and C<grey> are accepted.

=cut

# Per-request state, kept in main:: so it is shared no matter which
# package the library was loaded into
$main::ui_page_assets_done ||= 0;

# Valid widget states, and aliases accepted for convenience
my %ui_states = (
	'success' => 'success',	'ok' => 'success',
	'warning' => 'warning',	'warn' => 'warning',
	'danger' => 'danger',	'error' => 'danger',	'err' => 'danger',
	'info' => 'info',
	'neutral' => 'neutral',	'off' => 'neutral',
	'secondary' => 'neutral',	'gray' => 'neutral',	'grey' => 'neutral',
	);

# Built-in icon set, as 16x16 SVG path data drawn with the current color.
# Each icon is one or more path definitions joined with |
my %ui_svg_icons = (
	'check'          => 'M3.5 8.5l3 3 6-6.5',
	'check-circle'   => 'M8 14.25A6.25 6.25 0 1 0 8 1.75a6.25 6.25 0 0 0 0 12.5z|M5.4 8.3l1.8 1.9 3.4-4',
	'x'              => 'M4.5 4.5l7 7|M11.5 4.5l-7 7',
	'x-circle'       => 'M8 14.25A6.25 6.25 0 1 0 8 1.75a6.25 6.25 0 0 0 0 12.5z|M6 6l4 4|M10 6l-4 4',
	'info-circle'    => 'M8 14.25A6.25 6.25 0 1 0 8 1.75a6.25 6.25 0 0 0 0 12.5z|M8 7.4v3.4|M8 5.1h.01',
	'question-circle' => 'M8 14.25A6.25 6.25 0 1 0 8 1.75a6.25 6.25 0 0 0 0 12.5z|M6.2 6.2a1.8 1.8 0 1 1 2.6 1.8c-.55.28-.8.6-.8 1.15v.25|M8 11.3h.01',
	'warning'        => 'M8 2.6l6.4 10.4H1.6L8 2.6z|M8 6.8v2.7|M8 11.3h.01',
	'search'         => 'M7 11.25a4.25 4.25 0 1 0 0-8.5 4.25 4.25 0 0 0 0 8.5z|M10.2 10.2l3.3 3.3',
	'external'       => 'M6.5 4H4a1.5 1.5 0 0 0-1.5 1.5V12A1.5 1.5 0 0 0 4 13.5h6.5A1.5 1.5 0 0 0 12 12V9.5|M9.5 2.5h4v4|M13.3 2.7L7.8 8.2',
	'chevron-down'   => 'M4 6l4 4 4-4',
	'chevron-up'     => 'M4 10l4-4 4 4',
	'chevron-right'  => 'M6 4l4 4-4 4',
	'chevron-left'   => 'M10 4L6 8l4 4',
	'arrow-right'    => 'M2.8 8h10|M9 4.2L12.8 8 9 11.8',
	'plus'           => 'M8 3v10|M3 8h10',
	'minus'          => 'M3 8h10',
	'refresh'        => 'M2.75 6.5a5.5 5.5 0 0 1 10.5 0|M13.25 3.5v3h-3|M13.25 9.5a5.5 5.5 0 0 1-10.5 0|M2.75 12.5v-3h3',
	'play'           => 'M5.5 3.6v8.8L12.5 8z',
	'pause'          => 'M4 3.6h2.5v8.8H4z|M9.5 3.6H12v8.8H9.5z',
	'stop'           => 'M4.7 4.7h6.6v6.6H4.7z',
	'power'          => 'M8 2.2v5.6|M11.4 4.4a5.4 5.4 0 1 1-6.8 0',
	'clock'          => 'M8 14.25A6.25 6.25 0 1 0 8 1.75a6.25 6.25 0 0 0 0 12.5z|M8 4.8V8l2.2 1.4',
	'star'           => 'M8 1.5l2 4.1 4.5.7-3.25 3.2.75 4.5L8 11.9l-4 2.1.75-4.5L1.5 6.3 6 5.6z',
	'hard-drive'     => 'M3 2.5h10l1.5 7v4H1.5v-4z|M1.5 9.5h13|M4 11.5h.01|M7 11.5h.01',
	'database'       => 'M8 6.3c3 0 5.4-.9 5.4-2s-2.4-2-5.4-2-5.4.9-5.4 2 2.4 2 5.4 2z|M2.6 4.3v7.4c0 1.1 2.4 2 5.4 2s5.4-.9 5.4-2V4.3|M2.6 8c0 1.1 2.4 2 5.4 2s5.4-.9 5.4-2',
	'shield'         => 'M8 1.8l5.2 2v4c0 3.2-2.2 5.3-5.2 6.4C4.8 13.1 2.8 11 2.8 7.8v-4z',
	'server'         => 'M2 3.2h12v4.2H2z|M2 8.6h12v4.2H2z|M4.6 5.3h.01|M4.6 10.7h.01',
	'gear'           => 'M8 10.4a2.4 2.4 0 1 0 0-4.8 2.4 2.4 0 0 0 0 4.8z|M8 1.8v2|M8 12.2v2|M1.8 8h2|M12.2 8h2|M3.6 3.6L5 5|M11 11l1.4 1.4|M12.4 3.6L11 5|M5 11l-1.4 1.4',
	'user'           => 'M8 8a2.6 2.6 0 1 0 0-5.2A2.6 2.6 0 0 0 8 8z|M2.9 13.6a5.4 5.4 0 0 1 10.2 0',
	'unplug'         => 'M12.7 3.3l1.8-1.8|M1.5 14.5l1.8-1.8|M8 4l4 4 1.5-1.5a1.6 1.6 0 0 0 0-2.3l-1.7-1.7a1.6 1.6 0 0 0-2.3 0z|M4.2 13.5a1.6 1.6 0 0 0 2.3 0L8 12 4 8l-1.5 1.5a1.6 1.6 0 0 0 0 2.3z|M5 9l1.7-1.7|M7 11l1.7-1.7',
	'trash'          => 'M2.8 4.2h10.4|M6.2 4V2.8h3.6V4|M4.2 4.4l.5 8a1.4 1.4 0 0 0 1.4 1.3h3.8a1.4 1.4 0 0 0 1.4-1.3l.5-8|M6.6 7v4|M9.4 7v4',
	'download'       => 'M8 2.5v7|M4.8 6.7L8 9.9l3.2-3.2|M3 12.5h10',
	'upload'         => 'M8 9.5v-7|M4.8 5.3L8 2.1l3.2 3.2|M3 12.5h10',
	'edit'           => 'M9.8 3.1l3.1 3.1L6 13.1l-3.6.5.5-3.6z|M8.6 4.3l3.1 3.1',
	'terminal'       => 'M1.8 3h12.4v10H1.8z|M4.5 6.3L7 8.4l-2.5 2.1|M8.5 10.7h3',
	'filter'         => 'M2.5 3.5h11L9.8 8.4v4.3l-3.6-1.6V8.4z',
	'book'           => 'M8 3.4C6.9 2.6 5.3 2.2 2.8 2.3v10.3c2.5-.1 4.1.3 5.2 1.1 1.1-.8 2.7-1.2 5.2-1.1V2.3c-2.5-.1-4.1.3-5.2 1.1z|M8 3.4v10.3',
	'globe'          => 'M8 14.25A6.25 6.25 0 1 0 8 1.75a6.25 6.25 0 0 0 0 12.5z|M2 8h12|M8 1.9c1.7 1.8 2.6 3.9 2.6 6.1S9.7 12.3 8 14.1C6.3 12.3 5.4 10.2 5.4 8S6.3 3.7 8 1.9z',
	'dot'            => 'M8 10.5a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5z',
	'ellipsis'       => 'M3.5 9a1 1 0 1 0 0-2 1 1 0 0 0 0 2z|M8 9a1 1 0 1 0 0-2 1 1 0 0 0 0 2z|M12.5 9a1 1 0 1 0 0-2 1 1 0 0 0 0 2z',
	'menu'           => 'M2.5 4.2h11|M2.5 8h11|M2.5 11.8h11',
	'home'           => 'M2.5 7.6L8 2.8l5.5 4.8|M4 6.6v6.6h8V6.6|M6.6 13.2V9.4h2.8v3.8',
	'folder'         => 'M1.8 4.2h4.4l1.5 1.5h6.5v7.1H1.8z',
	'folder-plus'    => 'M1.8 4.2h4.4l1.5 1.5h6.5v7.1H1.8z|M8 7.4v3.6|M6.2 9.2h3.6',
	'file'           => 'M4 1.8h5.4l3 3v9.4H4z|M9.4 1.8v3h3',
	'file-plus'      => 'M4 1.8h5.4l3 3v9.4H4z|M9.4 1.8v3h3|M8 7.4v3.8|M6.1 9.3h3.8',
	'copy'           => 'M5.8 5.8h7.4v7.4H5.8z|M10.2 5.8V3.4a.6.6 0 0 0-.6-.6H3.4a.6.6 0 0 0-.6.6v6.2a.6.6 0 0 0 .6.6h2.4',
	'scissors'       => 'M4.5 6.4a1.9 1.9 0 1 0 0-3.8 1.9 1.9 0 0 0 0 3.8z|M4.5 13.4a1.9 1.9 0 1 0 0-3.8 1.9 1.9 0 0 0 0 3.8z|M13.5 3.2L6.1 8|M13.5 12.8L6.1 8',
	'clipboard'      => 'M5.5 3.2H4a1 1 0 0 0-1 1v8.6a1 1 0 0 0 1 1h8a1 1 0 0 0 1-1V4.2a1 1 0 0 0-1-1h-1.5|M5.8 2.2h4.4v2H5.8z',
	'archive'        => 'M2 3h12v3H2z|M3 6v7h10V6|M6.4 9h3.2',
	'unarchive'      => 'M3 9.5v3.5h10V9.5|M3 9.5h10|M8 9.5V2.8|M5.5 5.3L8 2.8l2.5 2.5',
	'key'            => 'M10.5 8.5a3 3 0 1 0 0-6 3 3 0 0 0 0 6z|M8.4 7.6l-5.9 5.9|M4.3 11.2l1.4 1.4|M6.1 9.4l1.4 1.4',
	'tag'            => 'M2.2 2.2h5.6l6 6-5.6 5.6-6-6z|M5.2 5.2h.01',
	'lock'           => 'M4 7.2h8v6.3H4z|M5.6 7.2V5.4a2.4 2.4 0 0 1 4.8 0v1.8|M8 10.1h.01',
	'link'           => 'M7 9l2-2|M9.9 10.1l1.3-1.3a2.6 2.6 0 0 0-3.7-3.7L6.2 6.4|M6.1 5.9L4.8 7.2a2.6 2.6 0 0 0 3.7 3.7l1.3-1.3',
	'bookmark'       => 'M4 2.5h8v11l-4-2.8-4 2.8z',
	'check-square'   => 'M2.8 2.8h10.4v10.4H2.8z|M5.3 8.2l1.9 1.9 3.6-4.1',
	'square-half'    => 'M2.8 2.8h10.4v10.4H2.8z|M8 2.8v10.4|M8 5.3h5.2|M8 7.8h5.2|M8 10.3h5.2',
	'cursor-text'    => 'M5.5 2.5c1.4 0 2.5 1 2.5 2.4v6.2c0 1.4-1.1 2.4-2.5 2.4|M10.5 2.5c-1.4 0-2.5 1-2.5 2.4v6.2c0 1.4 1.1 2.4 2.5 2.4|M6 8h4',
	);

# Icons drawn filled rather than stroked
my %ui_svg_icons_filled = ( 'play' => 1, 'pause' => 1, 'stop' => 1,
			    'dot' => 1, 'ellipsis' => 1 );

# Default badge icons per state
my %ui_state_icons = (
	'success' => 'check-circle',
	'warning' => 'warning',
	'danger'  => 'x-circle',
	'info'    => 'info-circle',
	);

# _ui_state(state)
# Maps a caller-supplied state name or alias to a canonical state class
# suffix, defaulting to neutral
sub _ui_state
{
my ($state) = @_;
return $state && $ui_states{$state} ? $ui_states{$state} : 'neutral';
}

# _ui_text(&opts, key)
# Returns the escaped text option, preferring a raw key_html variant when
# the caller supplied pre-built HTML. Returns undef if both are absent or empty.
sub _ui_text
{
my ($opts, $key) = @_;
return $opts->{$key.'_html'} if (defined($opts->{$key.'_html'}) &&
				 $opts->{$key.'_html'} ne '');
return &html_escape($opts->{$key}) if (defined($opts->{$key}) &&
				       $opts->{$key} ne '');
return undef;
}

# _ui_attrs(&attrs)
# Returns a copy of the given attribute hash without the undefined or empty
# values, ready for ui_tag. Boolean attributes like checked are added by the
# callers afterwards with an undefined value, which ui_tag_start emits bare.
sub _ui_attrs
{
my ($attrs) = @_;
my %rv;
foreach my $key (keys %$attrs) {
	my $value = $attrs->{$key};
	next if (!defined($value) || $value eq '');
	$rv{$key} = $value;
	}
return \%rv;
}

# _ui_class(@classes)
# Joins the given class names, skipping empty ones
sub _ui_class
{
return join(" ", grep { defined($_) && $_ ne '' } @_);
}

# _ui_join(&items)
# Joins a list of HTML fragments, accepting either an array reference or a
# single pre-built string, and skipping empty entries
sub _ui_join
{
my ($items) = @_;
return "" if (!defined($items));
return $items if (!ref($items));
return join("\n", grep { defined($_) && $_ ne '' } @$items);
}

# _ui_block(tag, content, [&attrs])
# Returns a block element whose content starts and ends on its own line,
# so that nested widgets stay readable in the page source
sub _ui_block
{
my ($tag, $content, $attrs) = @_;
return &ui_tag($tag, "\n".$content."\n", $attrs);
}

=head2 ui_svg_icon(name, [&opts])

Returns inline SVG for a named icon from the built-in set, drawn with the
current text color. Unlike ui_icon, this does not depend on any theme
icon font. Each icon has a CSS class identifying its name, such as
C<ui_svg_icon_trash>, for targeted styling. Options are :

=item size - Pixel size, defaulting to 16.

=item class - Additional CSS classes for the <svg> element.

=item title - Accessible label. Without it the icon is hidden from
screen readers.

=cut
sub ui_svg_icon
{
return &theme_ui_svg_icon(@_) if (defined(&theme_ui_svg_icon));
my ($name, $opts) = @_;
$opts ||= {};
my $paths = $ui_svg_icons{$name};
return "" if (!$paths);
my $size = int($opts->{'size'} || 16);
my %attrs = ( 'class' => &_ui_class('ui_svg_icon', 'ui_svg_icon_'.$name,
				  $opts->{'class'}),
	      'width' => $size,
	      'height' => $size,
	      'viewBox' => '0 0 16 16',
	      'fill' => $ui_svg_icons_filled{$name} ? 'currentColor' : 'none',
	      'stroke' => 'currentColor',
	      'stroke-width' => $name eq 'refresh' ? '1.8' : '1.5',
	      'stroke-linecap' => 'round',
	      'stroke-linejoin' => 'round' );
if (defined($opts->{'title'}) && $opts->{'title'} ne '') {
	$attrs{'role'} = 'img';
	$attrs{'aria-label'} = $opts->{'title'};
	}
else {
	$attrs{'aria-hidden'} = 'true';
	}
my $rv = &ui_tag_start('svg', \%attrs);
foreach my $p (split(/\|/, $paths)) {
	$rv .= &ui_tag('path', undef, { 'd' => $p });
	}
$rv .= &ui_tag_end('svg');
return $rv;
}

=head2 ui_code(text)

Returns the given text styled as inline code.

=cut
sub ui_code
{
return &theme_ui_code(@_) if (defined(&theme_ui_code));
my ($str) = @_;
return &ui_tag('code', &html_escape($str), { 'class' => 'ui_code' });
}

=head2 ui_tip(content-html, tip)

Wraps HTML content in a CSS tooltip, shown on hover or focus within the
content. Load ui_page_assets when using this outside a widget page.
The tip is text; HTML tags are stripped. For a question-mark help bubble,
use ui_help instead.

=cut
sub ui_tip
{
return &theme_ui_tip(@_) if (defined(&theme_ui_tip));
my ($content, $tip) = @_;
return &ui_tag('span', $content,
	{ 'class' => 'ui_tip', 'aria-label' => &html_strip($tip),
	  'data-tooltip' => undef });
}

####################### page structure functions

=head2 ui_page_assets([&opts])

Returns the <link> and <script> tags that load the widget stylesheet and
behavior script, exactly once per page. This is normally called
automatically by ui_page_start, but can also be passed in the head-stuff
parameter of ui_print_header to load the assets from the <head> section.
Options are :

=item nojs - Set to 1 to skip the behavior script.

=cut
sub ui_page_assets
{
return &theme_ui_page_assets(@_) if (defined(&theme_ui_page_assets));
my ($opts) = @_;
$opts ||= {};
return "" if ($main::ui_page_assets_done++);
my $pfx = &get_webprefix();

# Each file is linked with its modification time as the cache key, so a
# browser picks up a changed file at once instead of keeping the copy it
# cached under the Webmin version, which stays the same between edits
my $ver = &get_webmin_version() || 0;
my $key = sub {
	my ($file) = @_;
	my @st = stat("$root_directory/unauthenticated/$file");
	return @st ? $st[9] : $ver;
	};
my $rv = &ui_tag('link', undef,
	{ 'rel' => 'stylesheet',
	  'href' => "$pfx/unauthenticated/css/ui-lib.css?".
		    $key->("css/ui-lib.css") })."\n";
# The script tag carries the texts of the confirmation dialog, which the
# script builds itself
$rv .= &ui_tag('script', undef,
	{ 'src' => "$pfx/unauthenticated/js/ui-lib.js?".
		   $key->("js/ui-lib.js"),
	  'defer' => undef,
	  'data-ui-lib' => '1',
	  'data-ui-text-confirm' => $text{'ui_confirm'} || 'Please confirm',
	  'data-ui-text-ok' => $text{'ok'} || 'OK',
	  'data-ui-text-cancel' => $text{'cancel'} || 'Cancel',
	  'data-ui-text-close' => $text{'ui_close'} || 'Close' })
	if (!$opts->{'nojs'});
return $rv;
}

=head2 ui_page_start([&opts])

Returns HTML for the start of a widget page area, including the assets (if
not yet loaded) and an optional page header with a description and
actions. The page title itself is printed by ui_print_header as usual.
All other widgets, and any existing tabs, forms and tables that
should get the widget styling, should be placed between this and
ui_page_end. Options are :

=item title - Large page title text, for pages that do not already show
one in the theme header.

=item desc - Short description shown under the title.

=item help - URL of a help or documentation page, shown as a link with a
question-mark icon on the right.

=item help_title - Text for the help link, defaulting to "Help".

=item actions - HTML (or array ref of HTML fragments) for buttons or
links shown at the top right.

=item scheme - Color scheme for the page area. By default the light
palette is used; set to dark for the built-in dark palette, or to auto
to follow the browser's preferred color scheme. A theme can instead set
a data-ui-scheme attribute on the body or html element to control all
widget pages at once, or redefine the --ui-* CSS custom properties for
full control.

=item class - Additional CSS classes for the wrapper element.

=item id - HTML id for the wrapper element.

=cut
sub ui_page_start
{
return &theme_ui_page_start(@_) if (defined(&theme_ui_page_start));
my ($opts) = @_;
$opts ||= {};
my $rv = &ui_page_assets();
my $scheme = $opts->{'scheme'} && $opts->{'scheme'} =~ /^(dark|auto)$/ ?
		$opts->{'scheme'} : undef;
$rv .= &ui_tag_start('div', &_ui_attrs({
	'class' => &_ui_class('ui_page', $opts->{'class'}),
	'data-ui-scheme' => $scheme,
	'id' => $opts->{'id'} }))."\n";

# Optional header with title, description, help link and actions
my $title = &_ui_text($opts, 'title');
my $desc = &_ui_text($opts, 'desc');
my $actions = &_ui_join($opts->{'actions'});
my $help = "";
if ($opts->{'help'}) {
	my $htitle = defined($opts->{'help_title'}) ? $opts->{'help_title'} :
			$text{'ui_page_help'} || 'Help';
	$help = &ui_tag('a',
		&ui_svg_icon('question-circle', { 'size' => 15 }).
		&ui_tag('span', &html_escape($htitle)),
		{ 'class' => 'ui_page_help', 'href' => $opts->{'help'} });
	}
if (defined($title) || defined($desc) || $actions || $help) {
	my $titles = "";
	$titles .= &ui_tag('h1', $title, { 'class' => 'ui_page_title' })
		if (defined($title));
	$titles .= &ui_tag('p', $desc, { 'class' => 'ui_page_desc' })
		if (defined($desc));
	my $head = &_ui_block('div', $titles, { 'class' => 'ui_page_titles' });
	$head .= &ui_tag('div', $help.$actions, { 'class' => 'ui_page_actions' })
		if ($actions || $help);
	$rv .= &_ui_block('header', $head, { 'class' => 'ui_page_head' });
	}
return $rv;
}

=head2 ui_page_end

Returns HTML ending a page area started by ui_page_start.

=cut
sub ui_page_end
{
return &theme_ui_page_end(@_) if (defined(&theme_ui_page_end));
return &ui_tag_end('div');
}

####################### layout functions

=head2 ui_grid(&items, [&opts])

Returns HTML for a responsive grid of the given HTML fragments, typically
cards. By default columns are sized automatically to fit at least the
minimum width, wrapping on narrow screens. Options are :

=item cols - Fixed number of equal columns instead of automatic sizing.

=item min - Minimum column width for automatic mode, such as 320px.

=item template - Raw grid-template-columns value for unequal column
layouts, such as "minmax(280px,1fr) minmax(0,2fr)". Overrides cols. On
narrow screens the grid always collapses to one column.

=item gap - Gap between cells, as a CSS length.

=item align - Vertical cell alignment: stretch (default), start, center
or end. Stretch makes cells fill the row height.

=item class - Additional CSS classes.

=cut
sub ui_grid
{
return &theme_ui_grid(@_) if (defined(&theme_ui_grid));
my ($items, $opts) = @_;
$opts ||= {};
my @items = grep { defined($_) && $_ ne '' } @$items;
return "" if (!@items);
my $fixed = $opts->{'cols'} || $opts->{'template'};
# Unknown alignment values keep the default stretch behavior
my $align = ($opts->{'align'} || '') =~ /^(start|center|end)$/ ? $1 : undef;
my @style;
push(@style, "--ui-grid-cols:".int($opts->{'cols'}))
	if ($opts->{'cols'} && !$opts->{'template'});
push(@style, "--ui-grid-template:".$opts->{'template'})
	if ($opts->{'template'});
push(@style, "--ui-grid-min:".$opts->{'min'}) if ($opts->{'min'});
push(@style, "--ui-gap:".$opts->{'gap'}) if ($opts->{'gap'});
return &_ui_block('div', join("\n", @items), &_ui_attrs({
	'class' => &_ui_class('ui_grid', $fixed ? 'ui_grid_fixed' : undef,
			      $align ? 'ui_grid_'.$align : undef,
			      $opts->{'class'}),
	'style' => @style ? join(";", @style) : undef }));
}

=head2 ui_stack(&items, [&opts])

Returns HTML stacking the given fragments vertically with consistent
spacing. Options are C<gap> and C<class>.

Use C<ui_table_layout> to keep search controls, a table and pagination
close together:

    ui_stack([
        $search_row,
        ui_tag('div', $table, { class => 'ui_table_scroll' }),
        $pagination_row,
    ], { class => 'ui_table_layout' });

C<ui_table_scroll> lets wide tables scroll horizontally. Build each control
row with C<ui_cluster> and C<< align => 'between' >> to place text on the
left and controls on the right.

Spacing stays consistent with no results or page links. Inside C<ui_card>,
the layout uses compact padding. If the card has no header, it also has no
outer border and leaves extra space above the first row.

=cut
sub ui_stack
{
return &theme_ui_stack(@_) if (defined(&theme_ui_stack));
my ($items, $opts) = @_;
$opts ||= {};
my @items = grep { defined($_) && $_ ne '' } @$items;
return "" if (!@items);
return &_ui_block('div', join("\n", @items), &_ui_attrs({
	'class' => &_ui_class('ui_stack', $opts->{'class'}),
	'style' => $opts->{'gap'} ? "--ui-gap:".$opts->{'gap'} : undef }));
}

=head2 ui_cluster(&items, [&opts])

Returns HTML for a horizontal row of the given fragments — typically
buttons or badges — which wraps on narrow screens. Options are :

=item align - Horizontal alignment : start (default), center, end or
between.

=item gap - Gap between items, as a CSS length.

=item class - Additional CSS classes. Use ui_cluster_small for text fields
and single-select menus beside small action buttons. Fields match the
button height set by the theme, and menus fit their selected text.
Use ui_cluster_baseline to align mixed text sizes and inline controls on
the same baseline.

=cut
sub ui_cluster
{
return &theme_ui_cluster(@_) if (defined(&theme_ui_cluster));
my ($items, $opts) = @_;
$opts ||= {};
my @items = grep { defined($_) && $_ ne '' } @$items;
return "" if (!@items);
my $align = $opts->{'align'} || '';
return &_ui_block('div', join("\n", @items), &_ui_attrs({
	'class' => &_ui_class('ui_cluster',
			      $align =~ /^(center|end|between)$/ ?
				"ui_cluster_$align" : undef,
			      $opts->{'class'}),
	'style' => $opts->{'gap'} ? "--ui-gap:".$opts->{'gap'} : undef }));
}

=head2 ui_section_title(title, [&opts])

Returns HTML for a small uppercase heading above a group of widgets,
such as a card or a list, with optional links or buttons at its right.
It names a part of a page without the weight of a card header. Options
are :

=item title_html - Pre-built HTML in place of the title text.

=item actions - HTML (or array ref of fragments) shown at the right,
such as a link that clears or adds to the group below.

=item class - Additional CSS classes.

=item id - HTML id for the heading row.

=cut
sub ui_section_title
{
return &theme_ui_section_title(@_) if (defined(&theme_ui_section_title));
my ($title, $opts) = @_;
$opts ||= {};
my $text = &_ui_text({ 'title' => $title,
		       'title_html' => $opts->{'title_html'} }, 'title');
my $actions = &_ui_join($opts->{'actions'});
return "" if (!defined($text) && !$actions);
my $rv = &ui_tag('h2', defined($text) ? $text : "",
		 { 'class' => 'ui_section_title_text' });
$rv .= &ui_tag('div', $actions, { 'class' => 'ui_section_title_actions' })
	if ($actions);
return &_ui_block('div', $rv, &_ui_attrs({
	'class' => &_ui_class('ui_section_title', $opts->{'class'}),
	'id' => $opts->{'id'} }));
}

####################### card functions

# _ui_card_head(&opts)
# Builds the optional header section of a card from title, desc and
# actions options
sub _ui_card_head
{
my ($opts) = @_;
my $title = &_ui_text($opts, 'title');
my $desc = &_ui_text($opts, 'desc');
my $actions = &_ui_join($opts->{'actions'});
return "" if (!defined($title) && !defined($desc) && !$actions);
my $titles = "";
$titles .= &ui_tag('h2', $title, { 'class' => 'ui_card_title' })
	if (defined($title));
$titles .= &ui_tag('p', $desc, { 'class' => 'ui_card_desc' })
	if (defined($desc));
my $head = &_ui_block('div', $titles, { 'class' => 'ui_card_titles' });
$head .= &ui_tag('div', $actions, { 'class' => 'ui_card_actions' })
	if ($actions);
return &_ui_block('header', $head, { 'class' => 'ui_card_head' });
}

=head2 ui_card(&opts)

Returns HTML for a card — the primary container widget, drawn as a
surface with a border. Options are :

=item title - Card heading text.

=item desc - Short description under the heading.

=item actions - HTML (or array ref of fragments) shown at the top right
of the card, such as buttons, links or a badge.

=item body - HTML for the card content, which may include forms and
tables built with the existing ui functions.

=item footer - HTML shown in a separated footer area.

=item flush - Set to 1 to remove horizontal body padding, for full-bleed content
such as lists. Tables keep their own border and look better with the
padding.

=item state - Optional state name, which adds a colored accent border.

=item class - Additional CSS classes.

=item id - HTML id for the card element.

Include ui_page_assets when rendering outside ui_page_start.

=cut
sub ui_card
{
return &theme_ui_card(@_) if (defined(&theme_ui_card));
my ($opts) = @_;
$opts ||= {};
my $rv = &ui_card_start($opts);
$rv .= defined($opts->{'body'}) ? $opts->{'body'} : "";
$rv .= &ui_card_end($opts->{'footer'});
return $rv;
}

=head2 ui_card_start(&opts)

Returns HTML for the start of a card, for callers that print content
progressively. Takes the same options as ui_card except body and
footer, and must be followed by ui_card_end.

=cut
sub ui_card_start
{
return &theme_ui_card_start(@_) if (defined(&theme_ui_card_start));
my ($opts) = @_;
$opts ||= {};
my $rv = &ui_tag_start('section', &_ui_attrs({
	'class' => &_ui_class('ui_card',
			      $opts->{'state'} ?
				"ui_card_".&_ui_state($opts->{'state'}) : undef,
			      $opts->{'class'}),
	'id' => $opts->{'id'} }))."\n";
$rv .= &_ui_card_head($opts);
$rv .= &ui_tag_start('div', {
	'class' => &_ui_class('ui_card_body',
			      $opts->{'flush'} ? 'ui_card_flush' : undef) })."\n";
return $rv;
}

=head2 ui_card_end([footer])

Returns HTML for the end of a card started by ui_card_start, with an
optional HTML footer area.

=cut
sub ui_card_end
{
return &theme_ui_card_end(@_) if (defined(&theme_ui_card_end));
my ($footer) = @_;
my $rv = &ui_tag_end('div');
$rv .= &ui_tag('footer', $footer, { 'class' => 'ui_card_foot' })
	if (defined($footer) && $footer ne '');
$rv .= &ui_tag_end('section');
return $rv;
}

####################### data display functions

=head2 ui_stat(&opts)

Returns HTML for a single statistic tile with a large value and a label.
Options are :

=item value - The number or short value to display prominently.

=item label - Label text under the value.

=item desc - Smaller muted description under the label.

=item state - Optional state name to color the value.

=item href - Optional URL, making the whole tile a link.

=item icon - Optional icon name shown before the value.

=item shape - Square corners (square, the default) or rounded corners (rounded).

=item small - Set to 1 for a smaller value and icon.

=cut
sub ui_stat
{
return &theme_ui_stat(@_) if (defined(&theme_ui_stat));
my ($opts) = @_;
$opts ||= {};
my $value = &_ui_text($opts, 'value');
$value = "0" if (!defined($value));
my $body = &ui_tag('span',
	($opts->{'icon'} ?
		&ui_svg_icon($opts->{'icon'}, { 'size' => 20 })." " : "").$value,
	{ 'class' => &_ui_class('ui_stat_value',
				$opts->{'state'} ?
				  "ui_fg_".&_ui_state($opts->{'state'}) : undef) });
my $label = &_ui_text($opts, 'label');
$body .= &ui_tag('span', $label, { 'class' => 'ui_stat_label' })
	if (defined($label));
my $desc = &_ui_text($opts, 'desc');
$body .= &ui_tag('span', $desc, { 'class' => 'ui_stat_desc' })
	if (defined($desc));
return &_ui_block($opts->{'href'} ? 'a' : 'div', $body, &_ui_attrs({
	'class' => &_ui_class('ui_stat', ($opts->{'shape'} || '') eq 'rounded' ?
		'ui_stat_rounded' : 'ui_stat_square',
		$opts->{'small'} ? 'ui_stat_small' : undef),
	'href' => $opts->{'href'} }));
}

=head2 ui_stats(&stats, [&opts])

Returns HTML for a responsive row of statistic tiles. Each element of the
stats array is a hash reference in ui_stat format. Options are C<class>
for CSS classes, C<min> for minimum tile width, C<shape> for corner shape
and C<small> for smaller values and icons. Tile options override row defaults.

=cut
sub ui_stats
{
return &theme_ui_stats(@_) if (defined(&theme_ui_stats));
my ($stats, $opts) = @_;
$opts ||= {};
return "" if (!$stats || !@$stats);
# Apply row defaults to a copy so caller-owned tile options stay unchanged.
return &_ui_block('div', join("", map {
	&ui_stat({ 'shape' => $opts->{'shape'},
		   'small' => $opts->{'small'}, %$_ }) } @$stats),
	&_ui_attrs({
		'class' => &_ui_class('ui_stats', $opts->{'class'}),
		'style' => $opts->{'min'} ?
			"--ui-grid-min:".$opts->{'min'} : undef }));
}

=head2 ui_dl(&rows, [&opts])

Returns HTML for a description list of label and value pairs, for
displaying (rather than editing) information. Each row is either a two
or three element array reference of C<[ label, value-html, help-text ]>,
or a hash reference with keys :

=item label - Plain label text.

=item label_html - Pre-built HTML for the label, used instead of label.

=item value - Plain value text, which will be escaped.

=item value_html - Pre-built HTML for the value, used instead of value.

=item help - Plain help text shown as a question-mark tooltip after the
label.

Options are :

=item cols - Set to 2 to fit up to two pairs per line. Longer pairs take a full line before moving the value below its label.

=item wide - CSS width reserved for each label, such as 40%.

=item class - Additional CSS classes.

=cut
sub ui_dl
{
return &theme_ui_dl(@_) if (defined(&theme_ui_dl));
my ($rows, $opts) = @_;
$opts ||= {};
return "" if (!$rows || !@$rows);
my $body = "";
foreach my $row (@$rows) {
	next if (!defined($row));
	my ($label, $value, $help);
	if (ref($row) eq 'HASH') {
		# Row given as named parts, escaped unless supplied as HTML
		$label = defined($row->{'label_html'}) ? $row->{'label_html'}
			   : &html_escape($row->{'label'});
		$value = defined($row->{'value_html'}) ? $row->{'value_html'}
			   : &html_escape($row->{'value'});
		$help = $row->{'help'};
		}
	else {
		# Row given as a [ label, value-html, help ] array
		$label = &html_escape($row->[0]);
		$value = defined($row->[1]) ? $row->[1] : "";
		$help = $row->[2];
		}
	$body .= &ui_tag('div',
		&ui_tag('dt', $label.($help ? " ".&ui_help($help) : "")).
		&ui_tag('dd', $value),
		{ 'class' => 'ui_dl_row' });
	}
return &_ui_block('dl', $body, &_ui_attrs({
	'class' => &_ui_class('ui_dl',
			      $opts->{'cols'} && $opts->{'cols'} > 1 ?
				'ui_dl_cols' : undef,
			      $opts->{'class'}),
	'style' => $opts->{'wide'} ? "--ui-dl-label:".$opts->{'wide'} : undef }));
}

=head2 ui_badge(text, [state], [&opts])

Returns HTML for a status badge, such as "Running" in green. The state
is one of success, warning, danger, info or neutral. Options are :

=item icon - Icon name to show before the text, replacing the state's
default icon. Set to an empty string for no icon at all.

=item dot - Set to 1 to show a plain colored dot instead of an icon.

=item title - Tooltip text for the badge.

=item small - Set to 1 for a smaller badge, so it does not outweigh the text next to it. List rows already draw their badges small.

=item rounded - Set to 1 for rounded ends, instead of the square corners badges use by default.

=item class - Extra CSS class names for the badge.

=cut
sub ui_badge
{
return &theme_ui_badge(@_) if (defined(&theme_ui_badge));
my ($label, $state, $opts) = @_;
$opts ||= {};
$state = &_ui_state($state);
my $icon = "";
if ($opts->{'dot'}) {
	$icon = &ui_svg_icon('dot', { 'size' => 10 });
	}
elsif (defined($opts->{'icon'})) {
	$icon = $opts->{'icon'} eq '' ? "" :
		&ui_svg_icon($opts->{'icon'}, { 'size' => 13 });
	}
elsif ($ui_state_icons{$state}) {
	$icon = &ui_svg_icon($ui_state_icons{$state}, { 'size' => 13 });
	}
return &ui_tag('span', $icon.&ui_tag('span', &html_escape($label)),
	&_ui_attrs({ 'class' => &_ui_class('ui_badge', 'ui_badge_'.$state,
			$opts->{'small'} ? 'ui_badge_small' : undef,
			$opts->{'rounded'} ? 'ui_badge_rounded' : undef,
			$opts->{'class'}),
		     'title' => $opts->{'title'} }));
}

=head2 ui_action_button(label, [state], [&opts])

Returns a native button, or a link when href is supplied, using the
current theme's button styles. State accepts the same values and aliases
as ui_badge and defaults to neutral; the extra state primary uses the
theme's informational action style for the one main action of a form.
Labels are plain text. An empty label shows only the icon. Its title is
the tooltip and default accessible name; attrs can override aria-label.
Options are :

=item href - Destination URL. When present, renders an <a> instead of a
<button>. Use links for navigation and buttons for form actions.

=item type - Button type: button (the default), submit or reset. Ignored
for links. An ordinary button needs a caller-provided event handler.

=item size - small, normal (the default), or large.

=item shape - square corners (square, the default), rounded corners
(rounded), or rounded ends (pill).

=item icon - SVG icon name. Defaults to the state's badge icon. An empty
string suppresses the icon. Set dot to 1 to use a dot instead.

=item icon_after - Set to 1 to show the icon after the label, as for a
forward arrow.

=item disabled - Disables a button. A disabled link has no destination,
is marked aria-disabled and is removed from keyboard navigation.

=item name, value, form, id, title - Native HTML attributes. A submit
button's name and value are included only when it submits the form.

=item class - Additional CSS classes.

=item attrs - Additional HTML attributes, such as data-ui-confirm,
aria-label or target. Generated classes, type, href and disabled behavior
take precedence. Attribute values are escaped; event handlers are trusted
code supplied by the calling module.

Loads ui_page_assets once, and can also be used outside a ui_page.

=cut

# _ui_action_theme_classes(state, size)
# Returns the native theme classes for a normalized action state and size.
sub _ui_action_theme_classes
{
my ($state, $size) = @_;
my $button_class = {
	'neutral' => 'btn-default',
	'success' => 'btn-success',
	'warning' => 'btn-warning',
	'danger' => 'btn-danger',
	'info' => 'btn-info',
	'primary' => 'btn-info',
	}->{$state};
my $button_size = $size eq 'small' ? 'btn-xs' :
	$size eq 'large' ? 'btn-lg' : undef;
return ('btn', $button_class, $button_size);
}

sub ui_action_button
{
return &theme_ui_action_button(@_) if (defined(&theme_ui_action_button));
my ($label, $state, $opts) = @_;
$opts ||= {};
# Keep primary distinct from the badge states.
$state = ($state || '') eq 'primary' ? 'primary' : &_ui_state($state);
my $size = ($opts->{'size'} || '') =~ /\A(?:small|normal|large)\z/
	? $opts->{'size'} : 'normal';
my $shape = ($opts->{'shape'} || '') =~ /\A(?:square|rounded|pill)\z/
	? $opts->{'shape'} : 'square';
my $tag = defined($opts->{'href'}) ? 'a' : 'button';
my %attrs = %{$opts->{'attrs'} || {}};
my $disabled = $opts->{'disabled'} || exists($attrs{'disabled'});
my @theme_classes = &_ui_action_theme_classes($state, $size);
$attrs{'class'} = &_ui_class('ui_action', 'ui_action_'.$state,
	'ui_action_'.$size, 'ui_action_'.$shape, @theme_classes,
	$opts->{'class'}, $attrs{'class'});
# Preserve empty and zero values, which can be meaningful form values.
foreach my $name (qw(name value form id title)) {
	$attrs{$name} = $opts->{$name} if (defined($opts->{$name}));
	}
if ($tag eq 'a') {
	# Native links retain browser navigation and SPA link handling.
	delete(@attrs{qw(type disabled)});
	$attrs{'href'} = $opts->{'href'};
	if ($disabled) {
		# Removing href also prevents navigation when JavaScript is unavailable.
		delete($attrs{'href'});
		$attrs{'role'} = 'link';
		$attrs{'aria-disabled'} = 'true';
		$attrs{'tabindex'} = -1;
		}
	}
else {
	# Default to a non-submitting button even inside an existing form.
	delete($attrs{'href'});
	$attrs{'type'} = ($opts->{'type'} || '') =~ /\A(?:button|submit|reset)\z/
		? $opts->{'type'} : 'button';
	$attrs{'disabled'} = undef if ($disabled);
	}
# Match badge icons without borrowing badge or legacy button classes.
my $icon = '';
if ($opts->{'dot'}) {
	$icon = &ui_svg_icon('dot');
	}
else {
	my $name = defined($opts->{'icon'}) ? $opts->{'icon'} : $ui_state_icons{$state};
	$icon = &ui_svg_icon($name) if ($name);
	}
# Omit empty label markup to avoid a gap beside the icon
my $label_html = defined($label) && $label ne '' ?
	&ui_tag('span', &html_escape($label)) : '';
# Use the tooltip as the accessible name unless one was supplied
$attrs{'aria-label'} = $attrs{'title'}
	if ($label_html eq '' && defined($attrs{'title'}) &&
	    !defined($attrs{'aria-label'}));
return &ui_page_assets().&ui_tag($tag,
	&ui_tag('span', $opts->{'icon_after'} ? $label_html.$icon : $icon.$label_html,
		{ 'class' => 'ui_action_content' }), \%attrs);
}

=head2 ui_chip(text, [&opts])

Returns HTML for a small muted chip, such as a category or source label
next to a list entry, or one fact in a summary line. Options are :

=item state - Shows a colored dot before the text : success, warning,
danger, info or neutral, as for ui_badge. The chip itself stays muted,
so a row of chips reads as one line rather than a row of alerts.

=item icon - Icon name shown before the text instead of a dot.

=item title - Tooltip text for the chip.

=item id - HTML id for the chip.

=item attrs - Hash reference of additional attributes, such as data-*
values for a script that updates or hides the chip. The text sits in a
span with the ui_chip_text class, so a script can replace it without
touching the dot.

=item class - Additional CSS classes.

=cut
sub ui_chip
{
return &theme_ui_chip(@_) if (defined(&theme_ui_chip));
my ($label, $opts) = @_;
$opts ||= {};
my $icon = "";
if ($opts->{'state'}) {
	$icon = &ui_tag('span', &ui_svg_icon('dot', { 'size' => 12 }),
		{ 'class' => 'ui_chip_dot ui_fg_'.&_ui_state($opts->{'state'}) });
	}
elsif ($opts->{'icon'}) {
	$icon = &ui_svg_icon($opts->{'icon'}, { 'size' => 12 });
	}
return &ui_tag('span',
	$icon.&ui_tag('span', &html_escape($label), { 'class' => 'ui_chip_text' }),
	&_ui_attrs({ %{$opts->{'attrs'} || {}},
		     'class' => &_ui_class('ui_chip', $opts->{'class'}),
		     'id' => $opts->{'id'}, 'title' => $opts->{'title'} }));
}

=head2 ui_list(&items, [&opts])

Returns HTML for a stacked list of entries with titles, descriptions and
trailing details. Each item is a hash reference with keys :

=item title - Entry title text (or title_html for pre-built HTML).

=item desc - Secondary description line (or desc_html).

=item href - Optional URL, making the title a link.

=item badge - Optional array ref of [ text, state ] shown after the
title, or badge_html for arbitrary HTML.

=item tags - Optional array ref of plain strings shown as small chips
after the description.

=item meta - Muted text aligned to the right, such as a time or count.

=item actions - HTML for buttons or links aligned to the right.

=item icon - Optional icon name shown before the title.

=item state - Optional state name, which colors the icon.

=item chevron - Set to 1 to end the row with a chevron and make the whole
row open href, for entries that lead to another page.

Options are :

=item flush - Set to 1 when the list fills a flush card body, extending
row separators to the card edges.

=item icon_box - Set to 1 to draw each entry's icon in a small square
tile, which gives rows of files or databases more weight.

=item stacked - Set to 1 to put each entry's actions under its meta text,
aligned to the right, instead of beside it.

=item class - Additional CSS classes.

Include ui_page_assets when rendering outside ui_page_start.

=cut
sub ui_list
{
return &theme_ui_list(@_) if (defined(&theme_ui_list));
my ($items, $opts) = @_;
$opts ||= {};
return "" if (!$items || !@$items);
my $body = "";
foreach my $item (@$items) {
	next if (!defined($item));

	# Title line, with optional link and badge
	my $title = &_ui_text($item, 'title');
	$title = &ui_tag('a', $title,
			 { 'class' => 'ui_list_link', 'href' => $item->{'href'} })
		if (defined($title) && $item->{'href'});
	my $badge = defined($item->{'badge_html'}) ? $item->{'badge_html'} :
		    $item->{'badge'} ? &ui_badge(@{$item->{'badge'}}) : "";
	my $main = &ui_tag('div',
		(defined($title) ? $title : "").($badge ? " ".$badge : ""),
		{ 'class' => 'ui_list_title' });

	# Description line with chips
	my $desc = &_ui_text($item, 'desc');
	my $tags = $item->{'tags'} && @{$item->{'tags'}} ?
		join(" ", map { &ui_chip($_) } @{$item->{'tags'}}) : "";
	$main .= &ui_tag('div',
		(defined($desc) ? $desc : "").($tags ? " ".$tags : ""),
		{ 'class' => 'ui_list_desc' }) if (defined($desc) || $tags);

	# Leading icon, and trailing meta text and actions
	my $row = "";
	$row .= &ui_tag('span', &ui_svg_icon($item->{'icon'}),
		{ 'class' => &_ui_class('ui_list_icon',
					$item->{'state'} ?
					  "ui_fg_".&_ui_state($item->{'state'}) :
					  undef) }) if ($item->{'icon'});
	$row .= &_ui_block('div', $main, { 'class' => 'ui_list_main' });
	my $meta = &_ui_text($item, 'meta');
	my $actions = &_ui_join($item->{'actions'});
	$row .= &ui_tag('div',
		(defined($meta) ?
			&ui_tag('span', $meta, { 'class' => 'ui_list_meta' }) : "").
		$actions,
		{ 'class' => 'ui_list_side' }) if (defined($meta) || $actions);

	# A chevron repeating the title link, hidden from assistive technology
	# since the title already carries it; the stylesheet stretches it over
	# the row so the whole entry is clickable
	$row .= &ui_tag('a', &ui_svg_icon('chevron-right'),
		{ 'class' => 'ui_list_chevron', 'href' => $item->{'href'},
		  'aria-hidden' => 'true', 'tabindex' => '-1' })
		if ($item->{'chevron'} && $item->{'href'});
	$body .= &_ui_block('div', $row, { 'class' => 'ui_list_item' });
	}
return &_ui_block('div', $body, {
	'class' => &_ui_class('ui_list', $opts->{'flush'} ? 'ui_list_flush' : undef,
			      $opts->{'icon_box'} ? 'ui_list_icon_box' : undef,
			      $opts->{'stacked'} ? 'ui_list_stacked' : undef,
			      $opts->{'class'}) });
}

=head2 ui_feed(&events, [&opts])

Returns HTML for a simple activity feed of timestamped events in the
supplied order. Pass the newest event first for a reverse-chronological
feed. Each event is a hash reference with keys :

=item when - Time label, such as "5 minutes ago".

=item text - Event text (or text_html for pre-built HTML).

=item state - Optional state name, coloring the event marker.

Options are C<flush> and C<class>, as for ui_list.

=cut
sub ui_feed
{
return &theme_ui_feed(@_) if (defined(&theme_ui_feed));
my ($events, $opts) = @_;
$opts ||= {};
return "" if (!$events || !@$events);
my $body = "";
foreach my $e (@$events) {
	next if (!defined($e));
	my $state = $e->{'state'} ? &_ui_state($e->{'state'}) : undef;
	my $when = &_ui_text($e, 'when');
	my $etext = &_ui_text($e, 'text');
	my $item = "";
	$item .= &ui_tag('div', $when, { 'class' => 'ui_feed_when' })
		if (defined($when));
	$item .= &ui_tag('div', $etext, { 'class' => 'ui_feed_text' })
		if (defined($etext));
	$body .= &_ui_block('div', $item, {
		'class' => &_ui_class('ui_feed_item',
				      $state ? "ui_feed_$state" : undef) });
	}
return &_ui_block('div', $body, {
	'class' => &_ui_class('ui_feed', $opts->{'flush'} ? 'ui_feed_flush' : undef,
			      $opts->{'class'}) });
}

=head2 ui_empty_state(&opts)

Returns HTML for an empty-state message, used when a table or list has
nothing to show. Options are :

=item title - Main message text.

=item desc - Secondary explanation text.

=item icon - Icon name shown above the message.

=item actions - HTML for buttons or links offering a next step.

=cut
sub ui_empty_state
{
return &theme_ui_empty_state(@_) if (defined(&theme_ui_empty_state));
my ($opts) = @_;
$opts ||= {};
my $title = &_ui_text($opts, 'title');
$title = &html_escape($text{'ui_empty_state'} || 'Nothing to display')
	if (!defined($title));
my $desc = &_ui_text($opts, 'desc');
my $actions = &_ui_join($opts->{'actions'});
my $body = "";
$body .= &ui_tag('span', &ui_svg_icon($opts->{'icon'}, { 'size' => 22 }),
		 { 'class' => 'ui_empty_icon' }) if ($opts->{'icon'});
$body .= &ui_tag('div', $title, { 'class' => 'ui_empty_title' });
$body .= &ui_tag('div', $desc, { 'class' => 'ui_empty_desc' })
	if (defined($desc));
$body .= &ui_tag('div', $actions, { 'class' => 'ui_empty_actions' })
	if ($actions);
return &_ui_block('div', $body, { 'class' => 'ui_empty' });
}

=head2 ui_progress(value, [&opts])

Returns HTML for a progress bar showing the given value as a percentage
of 100, or of the max option. The result is clamped to the range 0 to
100. Options are :

=item label - Text shown above the bar, or before it in the inline
layout, or under the ring (or label_html for pre-built HTML).

=item state - State name coloring the bar, defaulting to info.

=item thresholds - Colors the bar by its value instead : success below
the first threshold, warning from there, danger from the second. Set to
1 for the defaults of 70 and 90, or to an array ref of two percentages.

=item max - The value that counts as 100%, defaulting to 100. Use it to
pass raw numbers such as bytes.

=item value - Text shown with the bar instead of the percentage, such as
"3.4 GB of 10 GB" (or value_html for pre-built HTML).

=item small - Set to 1 for a bare bar with no text at all.

=item inline - Set to 1 to show label, bar and value on one line, as in
a table cell or a list row.

=item inside - Set to 1 to show the value as a small marker riding on the
end of the bar, instead of at the right of the label row.

=item segments - Array ref of hash refs with pct (or value, against max),
state and label (or label_html), drawn as consecutive segments of one bar,
with a legend under it when segments have labels. The main value is then
their sum. Segments are drawn to a tenth of a percent, so that bars placed
one above the other line up, while the legend shows whole percentages. A
bar that shows more kinds of data than there are states can give a segment
a series from 1 to 6 instead of a state. A segment with empty set to 1 is
left blank and is not counted : it moves the segments after it along the
bar.

=item indeterminate - Set to 1 for a task of unknown progress, drawn as
a moving bar. The value is ignored.

=item ring - Set to 1 for a circular gauge with the value in its center,
sized by the size option in pixels, defaulting to 56.

Loads ui_page_assets once, and can also be used outside a ui_page.

=cut
sub ui_progress
{
return &theme_ui_progress(@_) if (defined(&theme_ui_progress));
my ($value, $opts) = @_;
$opts ||= {};
my $max = $opts->{'max'};
my $label = &_ui_text($opts, 'label');

# Segments each get a percentage, and together make up the total
my @segments;
if ($opts->{'segments'} && ref($opts->{'segments'}) eq 'ARRAY') {
	foreach my $s (@{$opts->{'segments'}}) {
		next if (ref($s) ne 'HASH');
		# The color class comes from the series when one is given,
		# and from the state otherwise. A blank segment has none.
		my $series = defined($s->{'series'}) &&
			     $s->{'series'} =~ /\A[1-6]\z/ ? $s->{'series'} : undef;
		my @of = defined($s->{'pct'}) ? ( $s->{'pct'} )
					      : ( $s->{'value'}, $max );
		push(@segments, {
			'pct' => &_ui_progress_pct($of[0], $of[1]),
			'width' => &_ui_progress_pct($of[0], $of[1], 1),
			'empty' => $s->{'empty'} ? 1 : 0,
			'tint' => $s->{'empty'} ? undef :
				  $series ? "ui_bg_series_$series" :
				  "ui_bg_".&_ui_state($s->{'state'} || 'info'),
			'label' => &_ui_text($s, 'label') });
		}
	}
my $pct = 0;
if (@segments) {
	# Add up the drawn widths, so that the total matches the bar
	$pct += $_->{'width'} foreach (grep { !$_->{'empty'} } @segments);
	$pct = &_ui_progress_pct($pct);
	}
else {
	$pct = &_ui_progress_pct($value, $max);
	}

# The color comes from the state, or from the thresholds the value crosses
my $state;
if ($opts->{'state'}) {
	$state = &_ui_state($opts->{'state'});
	}
elsif ($opts->{'thresholds'}) {
	my ($warn, $danger) = ref($opts->{'thresholds'}) eq 'ARRAY' ?
		@{$opts->{'thresholds'}} : (70, 90);
	$state = $pct >= $danger ? 'danger' :
		 $pct >= $warn ? 'warning' : 'success';
	}
else {
	$state = 'info';
	}
my $vtext = defined($opts->{'value_html'}) && $opts->{'value_html'} ne '' ?
		$opts->{'value_html'} :
	    defined($opts->{'value'}) ? &html_escape($opts->{'value'}) :
	    $pct."%";
my $indet = $opts->{'indeterminate'} ? 1 : 0;
my %aria = ( 'role' => 'progressbar',
	     'aria-valuemin' => 0,
	     'aria-valuemax' => 100 );
if ($indet) {
	$aria{'aria-busy'} = 'true';
	}
else {
	$aria{'aria-valuenow'} = $pct;
	}

# A ring is an SVG circle whose dash length is the percentage, drawn on a
# circle with a circumference of 100 units
if ($opts->{'ring'}) {
	my $size = int($opts->{'size'} || 56);
	# Invalid or subpixel sizes cannot be used to scale the stroke
	$size = 56 if ($size < 1);
	# The circle is 36 units across, so a stroke of 3 pixels is 3*36/size
	# units whatever the size
	my $stroke = sprintf("%.2f", 108 / $size);
	my $svg = &ui_tag_start('svg', {
			'class' => 'ui_progress_ring_svg',
			'width' => $size, 'height' => $size,
			'viewBox' => '0 0 36 36', 'aria-hidden' => 'true' }).
		  &ui_tag('circle', undef, {
			'class' => 'ui_progress_ring_track',
			'cx' => 18, 'cy' => 18, 'r' => 15.9155,
			'stroke-width' => $stroke }).
		  &ui_tag('circle', undef, {
			'class' => "ui_progress_ring_bar ui_fg_$state",
			'cx' => 18, 'cy' => 18, 'r' => 15.9155,
			'stroke-width' => $stroke,
			'stroke-dasharray' => ($indet ? 25 : $pct)." 100" }).
		  &ui_tag_end('svg');
	my $body = &ui_tag('span',
		$svg.&ui_tag('span', $indet ? "" : $vtext,
			     { 'class' => 'ui_progress_value' }),
		{ 'class' => 'ui_progress_ring_box' });
	$body .= &ui_tag('span', $label, { 'class' => 'ui_progress_label' })
		if (defined($label));
	return &ui_page_assets().&_ui_block('div', $body, {
		'class' => &_ui_class('ui_progress', 'ui_progress_ring',
				      $indet ? 'ui_progress_indeterminate' :
					       undef),
		%aria });
	}

# The bar itself, or the bars of a segmented one
my $bars = "";
if ($indet) {
	$bars = &ui_tag('div', undef,
			{ 'class' => "ui_progress_bar ui_bg_$state" });
	}
elsif (@segments) {
	foreach my $s (@segments) {
		$bars .= &ui_tag('div', undef, {
			'class' => &_ui_class('ui_progress_bar', $s->{'tint'}),
			'style' => "width:$s->{'width'}%" });
		}
	}
else {
	$bars = &ui_tag('div',
		$opts->{'inside'} ?
			&ui_tag('span', $vtext,
				{ 'class' => 'ui_progress_inside_value' }) : undef,
		{ 'class' => "ui_progress_bar ui_bg_$state",
		  'style' => "width:$pct%" });
	}
my $track = &ui_tag('div', $bars, { 'class' => 'ui_progress_track' });

# Legend for labelled segments
my $legend = "";
if (grep { defined($_->{'label'}) } @segments) {
	my $keys = "";
	foreach my $s (grep { !$_->{'empty'} } @segments) {
		$keys .= &ui_tag('span',
			&ui_tag('span', undef,
				{ 'class' => "ui_progress_dot $s->{'tint'}" }).
			(defined($s->{'label'}) ? $s->{'label'} : "")." ".
			&ui_tag('span', $s->{'pct'}."%",
				{ 'class' => 'ui_progress_value' }),
			{ 'class' => 'ui_progress_key' });
		}
	$legend = &ui_tag('div', $keys, { 'class' => 'ui_progress_legend' });
	}

# Put the text around the track according to the layout
my $body;
if ($opts->{'small'}) {
	$body = $track;
	}
elsif ($opts->{'inline'}) {
	$body = (defined($label) ?
		 &ui_tag('span', $label, { 'class' => 'ui_progress_label' }) :
		 "").
		$track.
		($indet ? "" :
		 &ui_tag('span', $vtext, { 'class' => 'ui_progress_value' }));
	}
else {
	my $head = &ui_tag('span', defined($label) ? $label : "");
	$head .= &ui_tag('span', $vtext, { 'class' => 'ui_progress_value' })
		if (!$opts->{'inside'} && !$indet);
	$body = &ui_tag('div', $head, { 'class' => 'ui_progress_head' }).
		$track.$legend;
	}
return &ui_page_assets().&_ui_block('div', $body, {
	'class' => &_ui_class('ui_progress',
		$opts->{'small'} ? 'ui_progress_sm' : undef,
		$opts->{'inline'} ? 'ui_progress_inline' : undef,
		$opts->{'inside'} ? 'ui_progress_inside' : undef,
		# Keep the marker within the track at either end
		$opts->{'inside'} && $pct < 8 ? 'ui_progress_inside_start' :
		$opts->{'inside'} && $pct > 92 ? 'ui_progress_inside_end' : undef,
		@segments ? 'ui_progress_segmented' : undef,
		$indet ? 'ui_progress_indeterminate' : undef),
	%aria });
}

# _ui_progress_pct(value, [max], [places])
# Converts a value into a percentage of max (100 by default), clamped to
# 0..100, treating anything that is not a number as 0. The result is a whole
# number, unless a number of decimal places to keep is given.
sub _ui_progress_pct
{
my ($value, $max, $places) = @_;
$value = 0 if (!defined($value) ||
	      $value !~ /\A-?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)\z/);
$max = 100 if (!defined($max) ||
	       $max !~ /\A(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)\z/ || $max <= 0);
my $pct = $value * 100 / $max;
$pct = 0 if ($pct < 0);
$pct = 100 if ($pct > 100);
return int($pct + 0.5) if (!$places);

# Spare zeros are dropped, so that a whole result reads the same either way
$pct = sprintf("%.${places}f", $pct);
$pct =~ s/\.?0+\z// if ($pct =~ /\./);
return $pct;
}

####################### new form controls

=head2 ui_toggle(&opts)

Returns HTML for an on/off switch, submitted like a checkbox. Options
are :

=item name - Name for this input.

=item value - Value submitted when on, defaulting to 1.

=item label - Text shown next to the switch.

=item checked - Set to 1 if on by default.

=item state - Color for the checked track: primary, success, warning, danger,
info or neutral (the default). C<error> aliases danger; secondary, gray and grey
alias neutral. Use primary for the theme's blue/accent toggle color.

=item outline - Set to 1 for a transparent track with a matching border and
thumb, using the state color when on.

=item round - Set to 1 for a fully rounded track and thumb. The default is
smaller with softened corners. Works with filled and outline styles.

=item disabled - Set to 1 to disable the switch.

=item attrs - Hash reference of additional attributes for the input, such
as a data-ui-confirm message.

=item class, id, form - As for other widgets.

=cut
sub ui_toggle
{
return &theme_ui_toggle(@_) if (defined(&theme_ui_toggle));
my ($opts) = @_;
$opts ||= {};
my $state = ($opts->{'state'} || '') eq 'primary' ? 'primary' :
	    &_ui_state($opts->{'state'});
my $value = defined($opts->{'value'}) ? $opts->{'value'} : 1;
my $attrs = &_ui_attrs({
	%{ $opts->{'attrs'} || {} },
	'type' => 'checkbox',
	'name' => $opts->{'name'},
	'value' => $value,
	'id' => defined($opts->{'id'}) ? $opts->{'id'} :
		defined($opts->{'name'}) ? $opts->{'name'}."_".$value : undef,
	'form' => $opts->{'form'} });
# An explicit empty value must be submitted as empty, not the browser's
# default checkbox value of "on"
$attrs->{'value'} = $value;
$attrs->{'checked'} = undef if ($opts->{'checked'});
$attrs->{'disabled'} = undef if ($opts->{'disabled'});
my $body = &ui_tag('input', undef, $attrs);
$body .= &ui_tag('span', &ui_tag('span', undef, { 'class' => 'ui_toggle_thumb' }),
		 { 'class' => 'ui_toggle_track', 'aria-hidden' => 'true' });
my $label = &_ui_text($opts, 'label');
$body .= &ui_tag('span', $label, { 'class' => 'ui_toggle_label' })
	if (defined($label));
return &ui_tag('label', $body,
	{ 'class' => &_ui_class('ui_toggle', 'ui_toggle_'.$state,
		$opts->{'outline'} ? 'ui_toggle_outline' : undef,
		$opts->{'round'} ? 'ui_toggle_round' : undef,
		$opts->{'class'}) });
}

=head2 ui_segmented(name, value, &options, [&opts])

Returns HTML for a row of joined buttons of which one is selected,
submitted like a group of radio buttons : the compact form of ui_radio
for two to four short choices, such as a mode or a view, which fits in
a card header or a toolbar. Each option is C<[ value, label ]> or a hash
reference with keys :

=item value - Value submitted when this option is selected.

=item label - Option text (or label_html for pre-built HTML).

=item icon - Optional icon name shown before the label.

=item title - Tooltip for the option.

=item disabled - Set to 1 to disable this option.

The first option is selected when the value matches none of them, so
one button is always down. Options are :

=item size - small or normal (the default).

=item disabled - Set to 1 to disable the whole control.

=item form - Id of the form the buttons belong to, when outside it.

=item class, id - As for other widgets.

The buttons are native radio inputs, parked invisibly over their labels
as the toggle switch does, so themes that wrap radio inputs in their own
markup keep working, and the arrow keys move between options.

=cut
sub ui_segmented
{
return &theme_ui_segmented(@_) if (defined(&theme_ui_segmented));
my ($name, $value, $options, $opts) = @_;
$opts ||= {};
# Accept [ value, label ] pairs as well as option hashes.
my @options = map { ref($_) eq 'ARRAY' ?
			{ 'value' => $_->[0], 'label' => $_->[1] } : $_ }
		  grep { ref($_) eq 'ARRAY' || ref($_) eq 'HASH' }
		       @{$options || []};
return "" if (!@options);
# Fall back to the first option so that one button is always selected.
if (!defined($value) ||
    !(grep { (defined($_->{'value'}) ? $_->{'value'} : '') eq $value }
	   @options)) {
	$value = defined($options[0]->{'value'}) ? $options[0]->{'value'} : '';
	}
my $body = "";
foreach my $o (@options) {
	my $oval = defined($o->{'value'}) ? $o->{'value'} : '';
	my $disabled = $opts->{'disabled'} || $o->{'disabled'};
	my $attrs = &_ui_attrs({
		'type' => 'radio',
		'name' => $name,
		'form' => $opts->{'form'} });
	# An empty value must be submitted as empty, not as the browser's
	# default of "on"
	$attrs->{'value'} = $oval;
	$attrs->{'checked'} = undef if ($oval eq $value);
	$attrs->{'disabled'} = undef if ($disabled);
	my $label = &_ui_text($o, 'label');
	$label = &html_escape($oval) if (!defined($label));
	$label = &ui_svg_icon($o->{'icon'}).$label if ($o->{'icon'});
	$body .= &ui_tag('label',
		&ui_tag('input', undef, $attrs).
		&ui_tag('span', $label, { 'class' => 'ui_segment_label' }),
		&_ui_attrs({
			'class' => &_ui_class('ui_segment',
				$disabled ? 'ui_segment_disabled' : undef),
			'title' => $o->{'title'} }));
	}
return &ui_tag('div', $body, &_ui_attrs({
	'class' => &_ui_class('ui_segmented',
			      ($opts->{'size'} || '') eq 'small' ?
				'ui_segmented_small' : undef,
			      $opts->{'class'}),
	'role' => 'radiogroup',
	'id' => $opts->{'id'} }));
}

=head2 ui_search(&opts)

Returns HTML for a search input with a magnifying-glass icon. Options
are :

=item name - Name for this input.

=item value - Initial contents.

=item placeholder - Hint text, defaulting to "Search".

=item filter - CSS selector of a container whose table rows or list
entries are filtered client-side as the user types, with no server
round-trip.

=item clear_href - URL without the search filter. Adds a clear icon inside
this input. Omit it when no filter is applied. Disabled inputs hide the icon.

=item clear_label - Tooltip and accessible name for the clear icon, defaulting
to "Clear search".

=item width - CSS width for the input.

=item size - Approximate width in characters, when width is not set.

=item attrs - Hash reference of additional attributes for the input.

=item disabled, class, id, form - As for other widgets.

=cut
sub ui_search
{
return &theme_ui_search(@_) if (defined(&theme_ui_search));
my ($opts) = @_;
$opts ||= {};
my $attrs = &_ui_attrs({
	%{ $opts->{'attrs'} || {} },
	'type' => 'search',
	'name' => $opts->{'name'},
	'id' => defined($opts->{'id'}) ? $opts->{'id'} : $opts->{'name'},
	'class' => &_ui_class('ui_input', 'ui_search_input', $opts->{'class'}),
	'value' => $opts->{'value'},
	'placeholder' => defined($opts->{'placeholder'}) ?
		$opts->{'placeholder'} : $text{'ui_search'},
	'size' => $opts->{'size'} ? int($opts->{'size'}) : undef,
	'form' => $opts->{'form'},
	'data-ui-filter' => $opts->{'filter'} });
$attrs->{'disabled'} = undef if ($opts->{'disabled'});
# Clearing a server-side filter follows its unfiltered URL without JavaScript.
my $clear = '';
if ($opts->{'clear_href'} && !$opts->{'disabled'}) {
	my $label = $opts->{'clear_label'} || $text{'ui_search_clear'};
	$clear = &ui_tag('a', &ui_svg_icon('x', { 'size' => 14 }), {
		'class' => 'ui_search_clear', 'href' => $opts->{'clear_href'},
		'title' => $label, 'aria-label' => $label });
	}
return &ui_tag('span',
	&ui_svg_icon('search', { 'size' => 14, 'class' => 'ui_search_icon' }).
	&ui_tag('input', undef, $attrs).$clear,
	&_ui_attrs({ 'class' => &_ui_class('ui_search',
				$clear ? 'ui_search_clearable' : undef),
		     'style' => $opts->{'width'} ?
				"width:".$opts->{'width'} : undef }));
}

=head2 ui_file_search(script)

Returns a search form for a file viewer or editor. The widget places it
beside the file selector named C<file> and selects matching lines in the
textarea named C<data>. Pass the name of the module's search script.

Themes can use C<module.info> to add search to multiple pages. List the
page names separated by spaces and specify one search script for them all.

    file_search=view.cgi edit.cgi
    file_search_script=find.cgi

The search script receives the query as C<q> by POST. It returns JSON
with C<matches> containing [filename, [escaped text, line number]] pairs
and an optional C<notice>. Line numbers start at one.

=cut
sub ui_file_search
{
return &theme_ui_file_search(@_) if (defined(&theme_ui_file_search));
my ($script) = @_;
return '' unless ($script);
my $label = $text{'ui_search_files'};
my $input = &ui_search({ 'name' => 'q', 'id' => 'ui_file_query', 'size' => 32,
	'placeholder' => $label, 'attrs' => { 'aria-label' => $label } });
my $form = &ui_tag('form', $input.' '.&ui_submit($text{'ui_search'}, ''),
	{ 'action' => $script, 'method' => 'post', 'class' => 'ui_form' });
# The widget script places the search form beside the file selector.
return &ui_page_assets().&ui_tag('div',
	&ui_cluster([ $form ], { 'align' => 'between' }).
	&ui_tag('div', '', { 'class' => 'ui_file_matches', 'aria-live' => 'polite',
		'data-empty' => $text{'ui_multi_nomatch'}, 'data-error' => $text{'ui_search_failed'} }),
	{ 'class' => 'ui_page ui_file_search', 'hidden' => undef });
}

=head2 ui_field(label, input-html, [&opts])

Returns HTML for one form field laid out vertically : the label above
the control and an optional help line under it, as the fields of a card
or a dialog are laid out when a label column would waste the width. The
control is raw HTML from ui_textbox, ui_select and friends, and may hold
several inputs, such as a text box followed by a chooser button; text
inputs stretch to the available width and buttons keep their size.
Options are :

=item for - Id of the input the label is for, which ui_textbox and most
input functions set to the input name.

=item help - Explanation shown under the control (or help_html).

=item label_html - Pre-built HTML in place of the label text.

=item class, id - As for other widgets.

=cut
sub ui_field
{
return &theme_ui_field(@_) if (defined(&theme_ui_field));
my ($label, $input, $opts) = @_;
$opts ||= {};
my $text = &_ui_text({ 'label' => $label,
		       'label_html' => $opts->{'label_html'} }, 'label');
my $rv = "";
$rv .= &ui_tag('label', $text, &_ui_attrs({
	'class' => 'ui_field_label', 'for' => $opts->{'for'} }))
	if (defined($text));
$rv .= &ui_tag('div', defined($input) ? $input : "",
	       { 'class' => 'ui_field_control' });
my $help = &_ui_text($opts, 'help');
$rv .= &ui_tag('div', $help, { 'class' => 'ui_field_help' })
	if (defined($help));
return &_ui_block('div', $rv, &_ui_attrs({
	'class' => &_ui_class('ui_field', $opts->{'class'}),
	'id' => $opts->{'id'} }));
}

####################### choice lists

=head2 ui_choice(name, value, &options, [&opts])

Returns HTML for a boxed list of options with a radio button each, where
an option can carry its own inputs next to its label and further fields
under it. It replaces the hand-built tables of radios and inputs of pages
like the backup destination selector : every option is a row that wraps
on narrow screens instead of a nested table, and all inputs stay visible,
so nothing moves when the choice changes; focusing an input selects its
option (done by ui-lib.js). For a plain list of radios with at most one
input each, use ui_radio_list; when the options are many or their fields
long, ui_select_switch shows only the fields of the chosen option. Each
option is a hash reference with keys :

=item value - Value submitted when this option is selected.

=item label - Option text (or label_html for pre-built HTML).

=item desc - Optional muted explanation under the label.

=item content - HTML for inputs shown right after the label, such as the
textbox or select the option needs.

=item fields - Array ref of further inputs shown under the option, each
as C<[ label, html ]> or a hash with label (or label_html) and html, laid
out in as many columns as fit.

=item disabled - Set to 1 to disable this option.

Options are :

=item class - Additional CSS classes.

=item id - HTML id for the list element.

The buttons themselves come from ui_oneradio, so a theme styles them as
it styles every other radio button; for that reason a label is plain
text, and anything else goes in content. A ui_radio_table row
C<[ value, label, html ]> becomes
C<{ 'value' => value, 'label' => label, 'content' => html }>.

=cut
sub ui_choice
{
return &theme_ui_choice(@_) if (defined(&theme_ui_choice));
my ($name, $value, $options, $opts) = @_;
$opts ||= {};
return "" if (!$options || !@$options);
my $body = "";
foreach my $o (@$options) {
	next if (ref($o) ne 'HASH');
	my $oval = defined($o->{'value'}) ? $o->{'value'} : '';

	# The button with its label, then the inline inputs, on the first line
	my $label = &_ui_text($o, 'label');
	my $head = &ui_oneradio($name, $oval,
				defined($label) ? $label : &html_escape($oval),
				defined($value) && $value eq $oval ? 1 : 0,
				undef, $o->{'disabled'} ? 1 : 0);
	my $content = &_ui_join($o->{'content'});
	$head .= &ui_tag('span', $content, { 'class' => 'ui_choice_content' })
		if ($content);
	my $item = &ui_tag('div', $head, { 'class' => 'ui_choice_head' });

	# Description and further fields under it
	my $desc = &_ui_text($o, 'desc');
	$item .= &ui_tag('div', $desc, { 'class' => 'ui_choice_desc' })
		if (defined($desc));
	$item .= &_ui_fields($o->{'fields'}, 'ui_choice');
	$body .= &_ui_block('div', $item, {
		'class' => &_ui_class('ui_choice_item',
			$o->{'disabled'} ? 'ui_choice_disabled' : undef) });
	}
return &_ui_block('div', $body, &_ui_attrs({
	'class' => &_ui_class('ui_choice', $opts->{'class'}),
	'role' => 'radiogroup',
	'id' => $opts->{'id'} }));
}

# _ui_fields(&fields, class-prefix)
# Returns the grid of labelled inputs under an option of ui_choice or
# ui_select_switch, or an empty string when there are none. Each field is
# [ label, html ] or a hash with label (or label_html) and html.
sub _ui_fields
{
my ($fields, $prefix) = @_;
return "" if (ref($fields) ne 'ARRAY' || !@$fields);
my $rv = "";
foreach my $f (@$fields) {
	my ($flabel, $fhtml);
	if (ref($f) eq 'HASH') {
		$flabel = &_ui_text($f, 'label');
		$fhtml = $f->{'html'};
		}
	elsif (ref($f) eq 'ARRAY') {
		$flabel = defined($f->[0]) ? &html_escape($f->[0]) : undef;
		$fhtml = $f->[1];
		}
	else {
		next;
		}
	$rv .= &ui_tag('div',
		(defined($flabel) ?
		 &ui_tag('span', $flabel,
			 { 'class' => $prefix.'_field_label' }) : "").
		&ui_tag('span', defined($fhtml) ? $fhtml : "",
			{ 'class' => $prefix.'_field_input' }),
		{ 'class' => $prefix.'_field' });
	}
return &_ui_block('div', $rv, { 'class' => $prefix.'_fields' });
}

=head2 ui_radio_list(name, value, &options, [&opts])

Returns HTML for a compact boxed list of radio buttons, one per line, each
with an optional input right after its label : the direct replacement of
ui_radio_table. The buttons sit at the left edge of the box, close to one
another. For options that need several fields or an explanation, use
ui_choice. Each option is a hash reference with keys value, label (plain
text), content (HTML shown after the label) and disabled, as for
ui_choice; the buttons come from ui_oneradio so that the theme styles
them. Options are class and id.

=cut
sub ui_radio_list
{
return &theme_ui_radio_list(@_) if (defined(&theme_ui_radio_list));
my ($name, $value, $options, $opts) = @_;
$opts ||= {};
return "" if (!$options || !@$options);
my $body = "";
foreach my $o (@$options) {
	next if (ref($o) ne 'HASH');
	my $oval = defined($o->{'value'}) ? $o->{'value'} : '';
	my $label = &_ui_text($o, 'label');
	my $item = &ui_oneradio($name, $oval,
				defined($label) ? $label : &html_escape($oval),
				defined($value) && $value eq $oval ? 1 : 0,
				undef, $o->{'disabled'} ? 1 : 0);
	my $content = &_ui_join($o->{'content'});
	$item .= &ui_tag('span', $content, { 'class' => 'ui_radio_list_content' })
		if ($content);
	$body .= &ui_tag('div', $item, {
		'class' => &_ui_class('ui_radio_list_item',
			$o->{'disabled'} ? 'ui_radio_list_disabled' : undef) });
	}
return &_ui_block('div', $body, &_ui_attrs({
	'class' => &_ui_class('ui_radio_list', $opts->{'class'}),
	'role' => 'radiogroup',
	'id' => $opts->{'id'} }));
}

=head2 ui_select_switch(name, value, &options, [&opts])

Returns HTML for a select whose choice decides which block of inputs is
shown under it : the alternative to ui_choice when the options are many
or their fields long, since only the block of the current choice takes
any space. Each option is a hash reference with keys value, label (the
select entry), desc, content and fields as for ui_choice, the last three
making up the option's block. The blocks of the other options are hidden,
and ui-lib.js switches them when the select changes; the inputs of hidden
blocks are still submitted with the form. Options are class and id for
the wrapper.

=cut
sub ui_select_switch
{
return &theme_ui_select_switch(@_) if (defined(&theme_ui_select_switch));
my ($name, $value, $options, $opts) = @_;
$opts ||= {};
my @options = grep { ref($_) eq 'HASH' } @{$options || []};
return "" if (!@options);
# A select defaults to its first option when the saved value is absent.
# Use that same value for the panels so the visible fields always agree.
if (!defined($value) ||
    !(grep { (defined($_->{'value'}) ? $_->{'value'} : '') eq $value }
	   @options)) {
	$value = defined($options[0]->{'value'}) ? $options[0]->{'value'} : '';
	}
my @sel;
my $panels = "";
foreach my $o (@options) {
	my $oval = defined($o->{'value'}) ? $o->{'value'} : '';
	push(@sel, [ $oval,
		     defined($o->{'label_html'}) ? $o->{'label_html'} :
		     defined($o->{'label'}) ? &html_escape($o->{'label'}) :
		     &html_escape($oval) ]);

	# The block for this option, hidden unless it is the current one. Its
	# inline content is shown as a first field labelled with the option
	# name, since the button that would have named it is not there
	my $panel = "";
	my $desc = &_ui_text($o, 'desc');
	$panel .= &ui_tag('div', $desc, { 'class' => 'ui_select_switch_desc' })
		if (defined($desc));
	my $content = &_ui_join($o->{'content'});
	$panel .= &ui_tag('div',
		&ui_tag('span', $sel[-1]->[1],
			{ 'class' => 'ui_select_switch_field_label' }).
		&ui_tag('span', $content,
			{ 'class' => 'ui_select_switch_field_input' }),
		{ 'class' => 'ui_select_switch_field ui_select_switch_content' })
		if ($content);
	$panel .= &_ui_fields($o->{'fields'}, 'ui_select_switch');
	next if ($panel eq '');
	my $attrs = { 'class' => 'ui_select_switch_panel',
		      'data-ui-switch-value' => $oval };
	$attrs->{'hidden'} = undef if ($oval ne $value);
	$panels .= &_ui_block('div', $panel, $attrs);
	}
my $select = &ui_select($name, $value, \@sel, undef, undef, undef, 0,
			"data-ui-switch='1'");
return &_ui_block('div', $select.$panels, &_ui_attrs({
	'class' => &_ui_class('ui_select_switch', $opts->{'class'}),
	'id' => $opts->{'id'} }));
}

####################### multiple selection

=head2 ui_multi_select_list(name, &values, &options, [&opts] | [size], [add-if-missing], [disabled?], [options-title], [values-title], [width])

Returns a scrolling checkbox list with selection links, an expandable filter
and a selection count beside the mode selector or links. It submits
newline-joined values under name; ui-lib.js keeps them in sync.
Missing selected values are added automatically. Labels are plain text by
default; positional calls also accept pre-escaped labels. Set html to 1 for
trusted label markup.

With no entries, it shows only empty_label, preserving the selection, mode
and children form values in hidden inputs. Nonempty lists load their assets
even outside ui_page_start.

Shift-click applies the clicked state from the last clicked entry to the
current one, skipping filtered, folded and disabled entries. Labels and row
backgrounds work too.

Accepts an options hash or the legacy trailing positional arguments.
Calls without an options hash preserve selected labels, attributes, value
order and pre-escaped label text. Newly selected entries are prepended as in the old
widget. Pass an options hash (even empty) for plain labels and option ordering.
Size, add-if-missing, titles and width are ignored.

=item name - HTML name for the input.

=item values - Array reference of selected scalars or [ value, label, attributes ] entries. Attributes are also retained when a selected entry is missing from options.

=item options - Array reference of [ value, label, attributes ] entries or hashes with keys value, label, suffix (muted text after the label), level (indentation depth), tag (chip at the right), disabled and attrs. Attributes may be a hash or trusted HTML attribute string, as in ui_select. disabled applies to the checkbox; title becomes a CSS tooltip around the checkbox label; style and class apply to the row. Widget identity and selection remain controlled by the library.

=item badges - An option hash may also contain a badges array. Each entry holds ui_badge arguments: [ label, state, options ]. Badges appear separately at the right, beside any tag. Their labels are escaped and included in filtering.

=item metadata - An option hash may contain an array of hashes with label, icon, title and state. These appear together in one compact badge at the right. Labels and tooltip titles are plain text and included in filtering. Unknown metadata should be omitted.

=item group - An option hash may contain a hash with label, icon, state and help. Consecutive options with the same group share a heading. Group labels are plain text and included in filtering. Optional help text appears in a ui_help tooltip beside the heading. Empty groups disappear when filtering; headings do not affect selection or submission order.

=item opts - Optional hash reference with the keys :

=item search - Show or hide the filter button; defaults to on above eight entries. The input opens to its left in reserved space.

=item bulk - Set to 0 to omit Select all and Invert selection. By default, these links appear above eight entries, affect visible, enabled entries and are omitted when disabled.

=item count - Show the selection count; defaults to on. Set to 0 to omit it.

=item html - Set to 1 to render labels as trusted HTML. Labels are escaped by default; values, suffixes and tags remain escaped.

=item placeholder - Hint text of the filter box.

=item empty_label - Plain text shown when there are no entries, defaulting to "No entries".

=item height - Height beyond which the list scrolls : a CSS length, 170px by default.

=item compact - Opt into tighter rows and a highlight for selected entries. Other callers keep their existing layout.

=item summary - Optional plain text displayed at the start of the toolbar. summary_icon adds an icon before it.

=item modes - Hash with name, value and options as for ui_select. The hide array lists modes that hide the list, such as "all servers". Set radios to 1 to use radio buttons.

=item children - Hash defining a switch that folds indented entries under their parent. Keys: name, value, checked, label or label_html, and note (a language key with $1 for the child count, shown beside the parent while folded). Folded selections are retained but excluded from the count.

=item disabled - Set to 1 to disable every input of the widget.

=item class - Extra CSS class names for the widget.

=item id - Widget HTML ID, ui_multi_ followed by the name by default. Explicit IDs also separate checkbox and filter IDs when forms reuse a field name.

=cut
sub ui_multi_select_list
{
return &theme_ui_multi_select_list(@_) if (defined(&theme_ui_multi_select_list));
my ($name, $values, $options, $opts) = @_;
my $legacy = ref($opts) ne 'HASH';
if (ref($opts) ne 'HASH') {
	# Retain the legacy positional disabled argument.
	$opts = { 'disabled' => $_[5] };
	}
my $dis = $opts->{'disabled'} ? 1 : 0;
# Separate controls in forms that share a submitted field name.
my $inputname = defined($opts->{'id'}) ? $opts->{'id'} : $name;

# Normalize options without changing the caller's data.
my @items;
foreach my $o (@{$options || []}) {
	if (ref($o) eq 'HASH') {
		push(@items, { %$o });
		}
	elsif (ref($o) eq 'ARRAY') {
		push(@items, { 'value' => $o->[0], 'label' => $o->[1],
			      'attrs' => $o->[2] });
		}
	}
# Index options to add missing selections without repeated scans.
my %offered = map { defined($_->{'value'}) ? ($_->{'value'}, $_) : () } @items;
my %selected;
my @chosen;
foreach my $v (@{$values || []}) {
	my ($val, $label, $attrs) = ref($v) eq 'ARRAY' ? @$v : ($v);
	next if (!defined($val));
	next if ($selected{$val}++);
	my $item = $offered{$val};
	if (!$item) {
		$item = { 'value' => $val, 'label' => $label, 'attrs' => $attrs };
		push(@items, $item);
		$offered{$val} = $item;
		}
	# The old selected pane uses the label and attributes supplied in values.
	if ($legacy && ref($v) eq 'ARRAY') {
		$item->{'label'} = defined($label) && $label ne '' ? $label : $val;
		$item->{'attrs'} = $attrs;
		}
	push(@chosen, $item);
	}
foreach my $it (@items) {
	$it->{'value'} = '' if (!defined($it->{'value'}));
	$it->{'label'} = $it->{'value'}
		if (!defined($it->{'label'}) || $it->{'label'} eq '');
	my $tags = $it->{'attrs'};
	my %attrs;
	if (ref($tags) eq 'HASH') {
		# Copy and normalize attribute names without changing caller data.
		%attrs = map { lc($_), $tags->{$_} } keys %$tags;
		}
	else {
		# Parse legacy tags without splitting quoted values.
		$tags ||= '';
		while ($tags =~ /\G\s*([a-z_:][a-z0-9_.:-]*)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'<>`]+)))?/gci) {
			my ($name, $double, $single, $bare) = ($1, $2, $3, $4);
			$attrs{lc($name)} = defined($double) ? $double :
					   defined($single) ? $single : $bare;
			}
		}
	# HTML boolean attributes are true whenever present, even disabled="false".
	$it->{'disabled'} ||= exists($attrs{'disabled'});
	delete($attrs{'disabled'});
	$it->{'attrs'} = \%attrs;
	}
@chosen = grep { $selected{$_->{'value'}} } @items if (!$legacy);

# Resolve the mode selector and initial list visibility.
my $modes = $opts->{'modes'};
my $hasmodes = ref($modes) eq 'HASH' && defined($modes->{'name'}) &&
	       ref($modes->{'options'}) eq 'ARRAY';
my @hide = $hasmodes ? @{$modes->{'hide'} || []} : ();
my $hidden = $hasmodes && defined($modes->{'value'}) &&
	     (grep { $_ eq $modes->{'value'} } @hide) ? 1 : 0;

# Resolve the optional child-folding switch.
my $children = ref($opts->{'children'}) eq 'HASH' &&
	       defined($opts->{'children'}->{'name'}) ?
			$opts->{'children'} : undef;
my $folded = $children && $children->{'checked'} ? 1 : 0;

my $count = '';
if (!defined($opts->{'count'}) || $opts->{'count'}) {
	# Exclude folded children, retaining their submitted values.
	my $nchosen = grep { !$folded || !$_->{'level'} } @chosen;
	my $cattrs = { 'class' => 'ui_multi_count' };
	$cattrs->{'hidden'} = undef if (!$nchosen || $hidden);
	$count = &ui_tag('span',
		&html_escape(&text('ui_multi_selected', $nchosen)), $cattrs);
	}
my $counted = 0;
my $search = defined($opts->{'search'}) ? $opts->{'search'} : @items > 8;

# Empty lists need only a plain label; retain their submitted values.
if (!@items) {
	my $empty = &ui_tag('span', &html_escape(
		defined($opts->{'empty_label'}) ? $opts->{'empty_label'} :
		$text{'ui_multi_noentries'})).
		&ui_hidden($name, '');
	if (!$dis) {
		$empty .= &ui_hidden($modes->{'name'}, $modes->{'value'})
			if ($hasmodes && defined($modes->{'value'}));
		$empty .= &ui_hidden($children->{'name'},
			defined($children->{'value'}) ? $children->{'value'} : 1)
			if ($folded);
		}
	return $empty;
	}

my $note = $children ? $children->{'note'} : undef;
# Count children for each parent's folded summary.
my $last;
foreach my $it (@items) {
	if ($it->{'level'}) {
		$last->{'kids'}++ if ($last);
		}
	else {
		$last = $it;
		}
	}

# Render the mode selector and count.
my $rv = "";
if ($hasmodes) {
	# ui_radio accepts HTML, so escape these plain-text labels first.
	my @radios = map {
		ref($_) eq 'ARRAY' ?
			[ $_->[0], &html_escape($_->[1] || $_->[0]), $_->[2] ] :
			[ $_, &html_escape($_) ]
		} @{$modes->{'options'}};
	$rv .= &ui_tag('div',
		($modes->{'radios'} ?
		    &ui_radio($modes->{'name'}, $modes->{'value'},
			      \@radios, $dis) :
		    &ui_select($modes->{'name'}, $modes->{'value'},
			       $modes->{'options'}, 1, 0, 0, $dis)).
		$count,
		{ 'class' => 'ui_multi_modes' });
	$counted = 1;
	}

# Larger lists get themed selection links, with actions scoped to this list.
my $tools = "";
if (defined($opts->{'summary'}) && $opts->{'summary'} ne '') {
	# Shared context belongs in the toolbar instead of every option.
	$tools .= &ui_tag('span',
		($opts->{'summary_icon'} ? &ui_svg_icon($opts->{'summary_icon'},
			{ 'size' => 14 }) : '').&html_escape($opts->{'summary'}),
		{ 'class' => 'ui_multi_summary' });
	}
if (!$dis && @items > 8 && (!defined($opts->{'bulk'}) || $opts->{'bulk'})) {
	my $links = &ui_links_row([
		&ui_tag('a', &html_escape($text{'ui_selall'}),
			{ 'href' => '#', 'class' => 'select_all',
			  'data-ui-multi-action' => 'all' }),
		&ui_tag('a', &html_escape($text{'ui_selinv'}),
			{ 'href' => '#', 'class' => 'select_invert',
			  'data-ui-multi-action' => 'invert' }) ]);
	# Keep the links and filter on the same toolbar.
	$links =~ s/<br>\s*$//i;
	# Keep link separators inside one flex item.
	$tools .= &ui_tag('div', $links, { 'class' => 'ui_multi_links' });
	}
$tools .= $count if (!$counted);
if ($search) {
	# Render the filter with clear and toggle buttons.
	my $hint = defined($opts->{'placeholder'}) ? $opts->{'placeholder'} :
		$text{'ui_multi_filter'};
	my $attrs = { 'type' => 'search', 'name' => $name.'_search',
		'id' => $inputname.'_search', 'class' => 'ui_input ui_search_input',
		'placeholder' => $hint, 'aria-label' => $hint,
		'data-ui-multi-search' => 1, 'autocomplete' => 'off' };
	$attrs->{'disabled'} = undef if ($dis);
	my $filter = &ui_tag('input', undef, $attrs);
	foreach my $action ( 'filter-clear', 'filter' ) {
		my $clear = $action eq 'filter-clear';
		my $battrs = {
			'type' => 'button',
			'class' => 'ui_multi_filter_button ui_multi_'.
				($clear ? 'filter_clear' : 'filter_toggle'),
			'data-ui-multi-action' => $action,
			'aria-label' => $text{$clear ? 'ui_multi_filter_clear' :
				'ui_multi_filter'},
			'aria-controls' => $inputname.'_search' };
		$battrs->{'aria-expanded'} = 'false' if (!$clear);
		$battrs->{'disabled'} = undef if ($dis);
		$filter .= &ui_tag('button',
			&ui_svg_icon($clear ? 'x-circle' : 'filter', { 'size' => 14 }),
			$battrs);
		}
	$tools .= &ui_tag('span', $filter,
		{ 'class' => 'ui_search ui_multi_filter' });
	}
my $body = $tools ? &ui_tag('div', $tools, { 'class' => 'ui_multi_tools' }) : '';

# Render themed checkboxes with optional suffixes, child counts and tags.
my $rows = "";
my ($lastgroup, $groupnum) = ('', 0);
foreach my $it (@items) {
	# Group headings never become selectable items or change option order.
	my $group = ref($it->{'group'}) eq 'HASH' ? $it->{'group'} : {};
	my $group_label = defined($group->{'label'}) ? $group->{'label'} : '';
	my $group_help = defined($group->{'help'}) ? $group->{'help'} : '';
	my $group_key = $group_label eq '' ? '' :
		join("\0", $group_label, $group->{'state'} || '',
			$group->{'icon'} || '', $group_help);
	if ($group_key ne '' && $group_key ne $lastgroup) {
		$groupnum++;
		$rows .= &ui_tag('div',
			&ui_svg_icon($group->{'icon'} || 'dot', { 'size' => 14 }).
			&ui_tag('span', &html_escape($group_label).
				($group_help ne '' ? ' '.&ui_help($group_help) : '')),
			{ 'class' => 'ui_multi_group ui_multi_group_' .
				&_ui_state($group->{'state'}),
			  'role' => 'heading', 'aria-level' => 3,
			  'data-ui-multi-heading' => $groupnum });
		}
	$lastgroup = $group_key;
	my $val = $it->{'value'};
	my $label = $opts->{'html'} ? $it->{'label'} :
		&html_escape($it->{'label'}, $legacy);
	# Filter on label text, excluding markup while retaining literal entities.
	my $filter_label = $opts->{'html'} ?
		&html_escape(&html_strip($label), 1) : $label;
	$label .= &ui_tag('span', &html_escape($it->{'suffix'}),
			  { 'class' => 'ui_multi_suffix' })
		if (defined($it->{'suffix'}) && $it->{'suffix'} ne '');
	# Checkbox renderers may place HTML outside their label element.
	my $ctags = "data-ui-multi-item='1'";
	$ctags .= ' aria-label="'.$filter_label.'"' if ($opts->{'html'});
	# Reuse the CSS tooltip for row titles, without a second native tooltip.
	my $tip = delete($it->{'attrs'}->{'title'});
	$ctags .= ' aria-description="'.&html_escape($tip, 1).'"'
		if (defined($tip) && $tip ne '');
	my $row = &ui_checkbox($inputname.'_item', $val, $label,
			       $selected{$val} ? 1 : 0,
			       $ctags,
			       $dis || $it->{'disabled'} ? 1 : 0);
	$row = &ui_tip($row, &html_escape($tip, 1))
		if (defined($tip) && $tip ne '');
	if ($note && $it->{'kids'}) {
		my $nattrs = { 'class' => 'ui_multi_note' };
		$nattrs->{'hidden'} = undef if (!$folded);
		$row .= &ui_tag('span',
			&html_escape(&text($note, $it->{'kids'})), $nattrs);
		}
	# Keep plain tags compatible while allowing separate state badges.
	my @badges = ref($it->{'badges'}) eq 'ARRAY' ?
		grep { ref($_) eq 'ARRAY' && defined($_->[0]) } @{$it->{'badges'}} : ();
	# Badges and metadata come first, so the tag chip stays a fixed
	# right-hand column across rows with and without badges.
	my $side = join('', map { &ui_badge(@$_) } @badges);
	# Several facts share one badge, with plain labels and accessible tooltips.
	my @metadata = ref($it->{'metadata'}) eq 'ARRAY' ?
		grep { ref($_) eq 'HASH' && defined($_->{'label'}) &&
			$_->{'label'} ne '' } @{$it->{'metadata'}} : ();
	if (@metadata) {
		my $parts = join('', map {
			&ui_tag('span',
				($_->{'icon'} ? &ui_svg_icon($_->{'icon'}, { 'size' => 13 }) : '').
				&ui_tag('span', &html_escape($_->{'label'})),
				&_ui_attrs({ 'class' => 'ui_multi_meta ui_multi_meta_' .
					&_ui_state($_->{'state'}),
					'title' => &html_escape($_->{'title'}) }))
			} @metadata);
		$side .= &ui_tag('span', $parts,
			{ 'class' => 'ui_badge ui_badge_neutral ui_badge_small '.
				'ui_badge_rounded ui_multi_metadata' });
		}
	$side .= &ui_chip($it->{'tag'})
		if (defined($it->{'tag'}) && $it->{'tag'} ne '');
	$row .= &ui_tag('span', $side,
		{ 'class' => &_ui_class('ui_multi_side', @badges ? 'ui_multi_badges' : undef) })
		if (length($side));
	# Lowercase in the browser, after UTF-8 bytes have been decoded.
	my $attrs = { %{$it->{'attrs'}}, %{&_ui_attrs({
		'class' => &_ui_class('ui_multi_item',
			$it->{'attrs'}->{'class'},
			$it->{'level'} ? 'ui_multi_level'.int($it->{'level'})
				       : undef,
			$it->{'disabled'} ? 'ui_multi_disabled' : undef),
		'data-ui-multi-level' => $it->{'level'} ? int($it->{'level'})
						       : undef,
		'data-ui-multi-group' => $group_key ne '' ? $groupnum : undef,
		'data-ui-multi-text' => join(" ",
			grep { defined($_) && $_ ne '' }
			     $filter_label.&html_escape($it->{'suffix'}, $legacy),
			     &html_escape($it->{'tag'}, $legacy),
			     &html_escape($group_label),
			     (map { &html_escape($_->[0]) } @badges),
			     (map { &html_escape($_->{'label'}).' '.
				&html_escape($_->{'title'}) } @metadata)) }) } };
	$attrs->{'hidden'} = undef if ($folded && $it->{'level'});
	$rows .= &ui_tag('div', $row, $attrs);
	}

# Include the initially hidden no-matches message.
$body .= &_ui_block('div',
	&_ui_block('div', $rows, { 'class' => 'ui_multi_items' }).
	&ui_tag('div', &ui_svg_icon('search', { 'size' => 14 })." ".
		&html_escape($text{'ui_multi_nomatch'}),
		{ 'class' => 'ui_multi_empty', 'hidden' => undef }),
	{ 'class' => 'ui_multi_list' });

# Render the child-folding switch.
if ($children) {
	$body .= &ui_tag('div',
		&ui_toggle({ 'name' => $children->{'name'},
			     'value' => defined($children->{'value'}) ?
					$children->{'value'} : 1,
			     'checked' => $folded,
			     'state' => 'primary',
			     'outline' => 1,
			     'label' => $children->{'label'},
			     'label_html' => $children->{'label_html'},
			     'attrs' => { 'data-ui-multi-action' => 'children' },
			     'disabled' => $dis }),
		{ 'class' => 'ui_multi_foot' });
	}

# Submit the selected values in the established newline-separated format.
$body .= &ui_hidden($name, join("\n", map { $_->{'value'} } @chosen));
my $battrs = { 'class' => 'ui_multi_body' };
$battrs->{'hidden'} = undef if ($hidden);
$rv .= &_ui_block('div', $body, $battrs);
my $attrs = &_ui_attrs({
	'class' => &_ui_class('ui_multi', $opts->{'class'},
			      $opts->{'compact'} ? 'ui_multi_compact' : undef,
			      $dis ? 'ui_multi_disabled' : undef),
	'id' => defined($opts->{'id'}) ? $opts->{'id'} : 'ui_multi_'.$name,
	'style' => $opts->{'height'} ?
		"--ui-multi-height:".$opts->{'height'} : undef,
	'data-ui-multi' => $name,
	'data-ui-multi-hide' => &html_escape(
		&convert_to_json([ map { "$_" } @hide ])),
	'data-ui-multi-text-selected' => $text{'ui_multi_selected'} });
# Have JavaScript retain the hidden input's initial order for resets.
$attrs->{'data-ui-multi-order'} = '' if ($legacy);
return &ui_page_assets().&_ui_block('div', $rv, $attrs);
}

####################### menus, dialogs and navigation

=head2 ui_dropdown(label, &items, [&opts])

Returns HTML for a drop-down menu : a button that opens a list of actions
under it. The menu is a native <details> element, so it opens and closes
without JavaScript; ui-lib.js adds closing on a click elsewhere or on
Escape, moving between the entries with the arrow keys, one open menu at
a time, and keeping the open menu inside the window. The button is drawn
like ui_action_button, so menus and buttons line up in a toolbar. Each
entry of the items array is a hash reference with keys :

=item label - Entry text (or label_html for pre-built HTML).

=item href - URL, making the entry a link. Without it the entry is a
button, which does something through the dialog option, a submit type,
or an event handler given in attrs.

=item icon - Icon name shown before the text.

=item desc - Muted second line under the text.

=item dialog - ID of a ui_dialog that the entry opens.

=item values - Hash reference of field names and values filled into
that dialog before it opens, as for ui_dialog_button.

=item state - danger, warning, success or info to color the entry, as for
an action that removes something.

=item disabled - Set to 1 to disable the entry.

=item type, name, value, form - For a button entry that submits a form,
as for ui_action_button.

=item attrs - Additional HTML attributes, such as data-ui-confirm.

An entry given as the string C<-> or as a hash with C<sep> set draws a
separator line; a hash with C<heading> set draws a small heading above
the entries that follow; a hash with C<html> set is inserted as given,
for an entry built elsewhere.

Options are :

=item icon - Icon name shown on the button before the label.

=item state, size, shape - As for ui_action_button.

=item caret - Set to 0 to leave out the arrow after the label.

=item align - Set to end to line the menu up with the right edge of the
button, for a menu at the right end of a toolbar.

=item title - Tooltip for the button, which also names it for screen
readers when the label is empty, as for an icon-only menu.

=item label_html - Pre-built HTML for the label.

=item width - Minimum width of the open menu, as a CSS length.

=item menu_class - Additional CSS classes for the menu panel.

=item class, id - As for other widgets.

Loads ui_page_assets once, and can also be used outside a ui_page.

=cut
sub ui_dropdown
{
return &theme_ui_dropdown(@_) if (defined(&theme_ui_dropdown));
my ($label, $items, $opts) = @_;
$opts ||= {};
my $state = &_ui_state($opts->{'state'});
my $size = ($opts->{'size'} || '') =~ /\A(?:small|normal|large)\z/ ?
		$opts->{'size'} : 'normal';
my $shape = ($opts->{'shape'} || '') =~ /\A(?:square|rounded|pill)\z/ ?
		$opts->{'shape'} : 'square';

# The button : an icon, the label and the arrow, inside the same surface
# as an action button
my $text = &_ui_text({ 'label' => $label,
		       'label_html' => $opts->{'label_html'} }, 'label');
my $content = "";
$content .= &ui_svg_icon($opts->{'icon'}) if ($opts->{'icon'});
$content .= &ui_tag('span', $text) if (defined($text));
$content .= &ui_svg_icon('chevron-down', { 'class' => 'ui_dropdown_caret' })
	if (!defined($opts->{'caret'}) || $opts->{'caret'});
my @theme_classes = &_ui_action_theme_classes($state, $size);
my $toggle = &ui_tag('summary',
	&ui_tag('span', $content, { 'class' => 'ui_action_content' }),
	&_ui_attrs({
		'class' => &_ui_class('ui_dropdown_toggle', 'ui_action',
				      'ui_action_'.$state, 'ui_action_'.$size,
				      'ui_action_'.$shape, @theme_classes),
		'role' => 'button',
		'aria-haspopup' => 'menu',
		'title' => $opts->{'title'},
		# An icon-only button is named by its tooltip
		'aria-label' => defined($text) ? undef : $opts->{'title'} }));

# The entries, separators and headings
my $menu = "";
foreach my $item (@{$items || []}) {
	next if (!defined($item));
	if (!ref($item)) {
		# A dash between entries is a separator
		$menu .= &ui_tag('hr', undef, { 'class' => 'ui_dropdown_sep' })
			if ($item eq '-');
		}
	elsif (ref($item) ne 'HASH') {
		next;
		}
	elsif ($item->{'sep'}) {
		$menu .= &ui_tag('hr', undef, { 'class' => 'ui_dropdown_sep' });
		}
	elsif (defined($item->{'heading'})) {
		$menu .= &ui_tag('div', &html_escape($item->{'heading'}),
			{ 'class' => 'ui_dropdown_heading',
			  'role' => 'presentation' });
		}
	elsif (defined($item->{'html'})) {
		$menu .= $item->{'html'};
		}
	else {
		$menu .= &_ui_dropdown_item($item);
		}
	}
my $panel = &_ui_block('div', $menu, &_ui_attrs({
	'class' => &_ui_class('ui_dropdown_menu', $opts->{'menu_class'}),
	'role' => 'menu',
	'style' => $opts->{'width'} ? "min-width:".$opts->{'width'} : undef }));
my $attrs = &_ui_attrs({
	'class' => &_ui_class('ui_dropdown',
			      ($opts->{'align'} || '') eq 'end' ?
				'ui_dropdown_end' : undef,
			      $opts->{'class'}),
	'id' => $opts->{'id'} });
$attrs->{'data-ui-dropdown'} = '1';
return &ui_page_assets().&_ui_block('details', $toggle.$panel, $attrs);
}

# _ui_dropdown_item(&item)
# Returns one entry of a ui_dropdown menu : a link when it has a URL,
# otherwise a button
sub _ui_dropdown_item
{
my ($item) = @_;
my $label = &_ui_text($item, 'label');
my $desc = &_ui_text($item, 'desc');
my $body = "";
$body .= &ui_svg_icon($item->{'icon'}, { 'class' => 'ui_dropdown_icon' })
	if ($item->{'icon'});
my $texts = defined($label) ?
	&ui_tag('span', $label, { 'class' => 'ui_dropdown_label' }) : "";
$texts .= &ui_tag('span', $desc, { 'class' => 'ui_dropdown_desc' })
	if (defined($desc));
$body .= &ui_tag('span', $texts, { 'class' => 'ui_dropdown_text' });
my %attrs = %{$item->{'attrs'} || {}};
my $disabled = $item->{'disabled'} || exists($attrs{'disabled'});
$attrs{'class'} = &_ui_class('ui_dropdown_item',
	$item->{'state'} ? 'ui_dropdown_'.&_ui_state($item->{'state'}) : undef,
	$item->{'class'}, $attrs{'class'});
$attrs{'role'} = 'menuitem';
if (defined($item->{'dialog'}) && $item->{'dialog'} ne '') {
	$attrs{'data-ui-dialog'} = $item->{'dialog'};
	$attrs{'data-ui-dialog-values'} = &convert_to_json($item->{'values'})
		if (ref($item->{'values'}) eq 'HASH');
	}
foreach my $name (qw(name value form id title)) {
	$attrs{$name} = $item->{$name} if (defined($item->{$name}));
	}
my $tag;
if (defined($item->{'href'})) {
	# A link entry, which loses its destination when disabled
	$tag = 'a';
	delete(@attrs{qw(type disabled)});
	if ($disabled) {
		$attrs{'aria-disabled'} = 'true';
		$attrs{'tabindex'} = -1;
		}
	else {
		$attrs{'href'} = $item->{'href'};
		}
	}
else {
	# A button entry, which does not submit a form unless asked to
	$tag = 'button';
	delete($attrs{'href'});
	$attrs{'type'} = ($item->{'type'} || '') =~ /\A(?:button|submit|reset)\z/ ?
			 $item->{'type'} : 'button';
	$attrs{'disabled'} = undef if ($disabled);
	}
return &ui_tag($tag, $body, \%attrs);
}

=head2 ui_dialog(&opts)

Returns HTML for a modal dialog, hidden until it is opened. The dialog is
a native <dialog> element, opened by any button or link carrying a
data-ui-dialog attribute holding the dialog's ID, as ui_dialog_button and
the dialog option of a ui_dropdown entry produce, and closed by its cross,
by Escape, by a click outside it, or by any control inside it carrying a
data-ui-dialog-close attribute. An opening control may carry a
data-ui-dialog-values attribute with a JSON object of field names and
values, which are filled into the dialog's inputs before it opens. The
dialog also receives a ui-dialog-open event then, whose detail holds the
opening element. Options are :

=item id - ID of the dialog, which the opening controls refer to.

=item title - Heading text (or title_html for pre-built HTML).

=item desc - Muted text under the heading, also read out with it.

=item text - Plain text for the contents, shown as a paragraph. Enough
for a notice or a confirmation.

=item body - HTML for the contents, usually inputs built with the
existing form functions, such as a ui_table_start table of rows. Shown
after the text when both are given.

=item buttons - Array reference of the buttons at the bottom, each a
hash reference with the keys of ui_action_button (label, state, icon,
type, name, value, disabled, attrs) plus C<close>, set to 1 for a button
that only closes the dialog, and C<autofocus>, set to 1 for the button
that should take the focus when the dialog opens. A button in a dialog
with a form submits it unless given another type. A plain string in
the array is inserted as given.

=item footer - Pre-built HTML (or array ref of fragments) for the
bottom, after the buttons.

=item close - Label for a button closing the dialog, added last; set
to 1 for the default "Close".

=item focus - Set to close to give that closing button the focus when
the dialog opens, so that Enter does not confirm a destructive action.
By default the first input, or else the first button, takes it.

=item form - Wraps the whole dialog in a <form>, so that Enter and the
submit buttons send it : the URL of the script to post to, or a hash
reference with keys action, method (post by default, or form-data for an
upload, or dialog for a form that only closes), id, name, target and
attrs. The body must then not open a form of its own.

=item icon - Icon name shown before the heading.

=item state - Colors the heading icon and the top edge of the dialog,
danger for a confirmation before something is removed, for instance.
Without an icon option the state's badge icon is shown.

=item size - small, normal (the default) or large, setting the width.

=item width - A CSS length for the width, instead of a size.

=item class, attrs - As for other widgets.

A notice is

 ui_dialog({ 'id' => 'oops', 'title' => $text{'warn'}, 'state' => 'warning',
             'text' => $text{'nothing'}, 'close' => 'OK' })

and a confirmation before something is removed is

 ui_dialog({ 'id' => 'rm', 'title' => $text{'delete'}, 'state' => 'danger',
             'form' => 'delete.cgi', 'text' => $text{'sure'},
             'buttons' => [ { 'label' => $text{'delete'}, 'state' => 'danger',
                              'icon' => 'trash' } ],
             'close' => $text{'cancel'}, 'focus' => 'close' })

Loads ui_page_assets once, and can also be used outside a ui_page.

=cut
sub ui_dialog
{
return &theme_ui_dialog(@_) if (defined(&theme_ui_dialog));
my ($opts) = @_;
$opts ||= {};
my $id = defined($opts->{'id'}) && $opts->{'id'} ne '' ? $opts->{'id'} :
		'ui_dialog_'.(++$main::ui_dialog_count);
my $size = ($opts->{'size'} || '') =~ /\A(?:small|normal|large)\z/ ?
		$opts->{'size'} : 'normal';
my $state = $opts->{'state'} ? &_ui_state($opts->{'state'}) : undef;
my $close_label = $text{'ui_close'} || 'Close';
# A form given as a URL is a form posting to that script
my $form = $opts->{'form'};
$form = { 'action' => $form } if (defined($form) && !ref($form) && $form ne '');
$form = undef if (ref($form) ne 'HASH');

# Heading with its icon, and the closing cross
my $title = &_ui_text($opts, 'title');
my $desc = &_ui_text($opts, 'desc');
my $icon = $opts->{'icon'} ||
	   ($state && $ui_state_icons{$state} ? $ui_state_icons{$state} : undef);
my $titles = &ui_tag('h2',
	($icon ? &ui_svg_icon($icon, { 'size' => 18 }) : "").
	&ui_tag('span', defined($title) ? $title : ""),
	{ 'class' => 'ui_dialog_title', 'id' => $id.'_title' });
$titles .= &ui_tag('p', $desc, { 'class' => 'ui_dialog_desc',
				 'id' => $id.'_desc' })
	if (defined($desc));
my $head = &_ui_block('div', $titles, { 'class' => 'ui_dialog_titles' });
$head .= &ui_tag('button', &ui_svg_icon('x'), {
	'type' => 'button',
	'class' => 'ui_dialog_x',
	'data-ui-dialog-close' => '1',
	'aria-label' => $close_label,
	'title' => $close_label });
my $inner = &_ui_block('header', $head, { 'class' => 'ui_dialog_head' });

# Contents : the plain text paragraph, then the HTML
my $body = "";
my $text_body = &_ui_text($opts, 'text');
$body .= &ui_tag('p', $text_body, { 'class' => 'ui_dialog_text' })
	if (defined($text_body));
$body .= $opts->{'body'} if (defined($opts->{'body'}));
$inner .= &_ui_block('div', $body, { 'class' => 'ui_dialog_body' });

# Footer : the buttons given as data, the pre-built HTML, then the
# closing button
my @footer;
foreach my $b (@{ref($opts->{'buttons'}) eq 'ARRAY' ? $opts->{'buttons'} : []}) {
	next if (!defined($b) || $b eq '');
	if (!ref($b)) {
		push(@footer, $b);
		}
	elsif (ref($b) eq 'HASH') {
		push(@footer, &_ui_dialog_button($b, $form ? 1 : 0));
		}
	}
push(@footer, &_ui_join($opts->{'footer'}));
if ($opts->{'close'}) {
	my $label = $opts->{'close'} eq '1' ? $close_label : $opts->{'close'};
	my %cattrs = ( 'data-ui-dialog-close' => '1' );
	$cattrs{'autofocus'} = undef if (($opts->{'focus'} || '') eq 'close');
	push(@footer, &ui_action_button($label, 'neutral',
		{ 'icon' => '', 'attrs' => \%cattrs }));
	}
my $footer = join("\n", grep { defined($_) && $_ ne '' } @footer);
$inner .= &_ui_block('footer', $footer, { 'class' => 'ui_dialog_foot' })
	if ($footer ne '');

# The optional form around everything
if ($form) {
	my %fattrs = %{$form->{'attrs'} || {}};
	$fattrs{'action'} = $form->{'action'} if (defined($form->{'action'}));
	my $method = $form->{'method'} || 'post';
	if ($method eq 'form-data') {
		# An upload form, as ui_form_start names it
		$fattrs{'method'} = 'post';
		$fattrs{'enctype'} = 'multipart/form-data';
		}
	else {
		$fattrs{'method'} = $method;
		}
	foreach my $name (qw(id name target)) {
		$fattrs{$name} = $form->{$name} if (defined($form->{$name}));
		}
	$fattrs{'class'} = &_ui_class('ui_dialog_form', $fattrs{'class'});
	$inner = &_ui_block('form', $inner, \%fattrs);
	}
my %attrs = %{$opts->{'attrs'} || {}};
$attrs{'class'} = &_ui_class('ui_dialog', 'ui_dialog_'.$size,
			     $state ? 'ui_dialog_'.$state : undef,
			     $opts->{'class'}, $attrs{'class'});
$attrs{'id'} = $id;
$attrs{'aria-labelledby'} = $id.'_title';
$attrs{'aria-describedby'} = $id.'_desc' if (defined($desc));
$attrs{'style'} = join(";", grep { defined($_) && $_ ne '' }
			($attrs{'style'}, "--ui-dialog-width:".$opts->{'width'}))
	if ($opts->{'width'});
return &ui_page_assets().&_ui_block('dialog', $inner, \%attrs);
}

# _ui_dialog_button(&button, has-form)
# Returns one footer button of a ui_dialog from its hash : an action
# button that submits the dialog's form, closes the dialog, or does what
# its own attributes say
sub _ui_dialog_button
{
my ($b, $has_form) = @_;
my %o = %$b;
my %attrs = %{$o{'attrs'} || {}};
$attrs{'data-ui-dialog-close'} = '1' if ($o{'close'});
$attrs{'autofocus'} = undef if ($o{'autofocus'});
$o{'attrs'} = \%attrs;
# A button in a form submits it, unless it only closes the dialog
$o{'type'} ||= $has_form && !$o{'close'} && !defined($o{'href'}) ?
		'submit' : 'button';
# A closing button has no icon unless given one
$o{'icon'} = '' if (!defined($o{'icon'}) && $o{'close'});
delete(@o{qw(label state close autofocus)});
return &ui_action_button($b->{'label'}, $b->{'state'}, \%o);
}

=head2 ui_dialog_button(label, dialog-id, [state], [&opts])

Returns a button that opens the ui_dialog with the given ID, drawn by
ui_action_button with the same state and options. The extra option
C<values> is a hash reference of field names and values to fill into the
dialog's inputs when it opens, as a rename button passes the current
name. Checkboxes and radios are checked when their value matches.

=cut
sub ui_dialog_button
{
return &theme_ui_dialog_button(@_) if (defined(&theme_ui_dialog_button));
my ($label, $dialog, $state, $opts) = @_;
my %o = %{$opts || {}};
my %attrs = %{$o{'attrs'} || {}};
$attrs{'data-ui-dialog'} = $dialog;
$attrs{'data-ui-dialog-values'} = &convert_to_json($o{'values'})
	if (ref($o{'values'}) eq 'HASH');
delete(@o{qw(values href)});
$o{'attrs'} = \%attrs;
return &ui_action_button($label, $state, \%o);
}

=head2 ui_breadcrumb(&items, [&opts])

Returns HTML for a breadcrumb trail, the path to the current location as
a row of links. Each item is a C<[ label, url ]> array reference, or a
hash reference with keys label (or label_html), href, icon and title.
An item without a URL is plain text. The last item is the current
location and is marked as such, whether or not it is a link. Options are :

=item label - Accessible name of the trail, "Breadcrumb" by default.

=item class, id - As for other widgets.

=cut
sub ui_breadcrumb
{
return &theme_ui_breadcrumb(@_) if (defined(&theme_ui_breadcrumb));
my ($items, $opts) = @_;
$opts ||= {};
my @items = grep { defined($_) && ref($_) } @{$items || []};
return "" if (!@items);
my $body = "";
for(my $i=0; $i<@items; $i++) {
	my $item = $items[$i];
	$item = { 'label' => $item->[0], 'href' => $item->[1] }
		if (ref($item) eq 'ARRAY');
	next if (ref($item) ne 'HASH');
	my $label = &_ui_text($item, 'label');
	my $content = "";
	$content .= &ui_svg_icon($item->{'icon'},
				 { 'class' => 'ui_breadcrumb_icon' })
		if ($item->{'icon'});
	$content .= &ui_tag('span', $label) if (defined($label));
	my $attrs = &_ui_attrs({
		'title' => $item->{'title'},
		# An icon-only item is named by its tooltip
		'aria-label' => defined($label) ? undef : $item->{'title'} });
	my $el;
	if (defined($item->{'href'}) && $item->{'href'} ne '') {
		$attrs->{'href'} = $item->{'href'};
		$el = &ui_tag('a', $content, $attrs);
		}
	else {
		$el = &ui_tag('span', $content, $attrs);
		}
	my $last = $i == $#items;
	my $li = { 'class' => &_ui_class('ui_breadcrumb_item',
					 $last ? 'ui_breadcrumb_current' : undef) };
	$li->{'aria-current'} = 'page' if ($last);
	$body .= &ui_tag('li', $el, $li);
	}
return &ui_page_assets().&ui_tag('nav',
	&ui_tag('ol', $body, { 'class' => 'ui_breadcrumb_list' }),
	&_ui_attrs({
		'class' => &_ui_class('ui_breadcrumb', $opts->{'class'}),
		'id' => $opts->{'id'},
		'aria-label' => defined($opts->{'label'}) ? $opts->{'label'} :
				$text{'ui_breadcrumb'} || 'Breadcrumb' }));
}

=head2 ui_pager(&opts)

Returns HTML for the page links of a long listing : arrows to the
previous and next pages, the first and last pages, and the pages around
the current one, with a gap where pages are left out. Returns nothing
when there is only one page. Options are :

=item page - The current page number, counting from 1.

=item pages - The number of pages.

=item href - URL to which a page number is appended, such as
C<index.cgi?dir=/etc&page=>.

=item url - Instead of href, a code reference called with a page number
and returning the URL of that page.

=item window - How many pages to show on each side of the current one,
2 by default.

=item label - Accessible name of the pager, "Pages" by default.

=item class, id - As for other widgets.

=cut
sub ui_pager
{
return &theme_ui_pager(@_) if (defined(&theme_ui_pager));
my ($opts) = @_;
$opts ||= {};
my $pages = int($opts->{'pages'} || 0);
return "" if ($pages < 2);
my $page = int($opts->{'page'} || 1);
$page = 1 if ($page < 1);
$page = $pages if ($page > $pages);
my $window = defined($opts->{'window'}) ? int($opts->{'window'}) : 2;
$window = 0 if ($window < 0);
my $url = ref($opts->{'url'}) eq 'CODE' ? $opts->{'url'} :
	  sub { (defined($opts->{'href'}) ? $opts->{'href'} : '').$_[0] };
my $link = sub {
	my ($p, $label, $class, $aria) = @_;
	return &ui_tag('a', $label, &_ui_attrs({
		'class' => &_ui_class('ui_pager_link', $class),
		'href' => &$url($p),
		'aria-label' => $aria }));
	};
my $dead = sub {
	my ($label, $class) = @_;
	return &ui_tag('span', $label, {
		'class' => &_ui_class('ui_pager_link', $class, 'ui_pager_disabled'),
		'aria-disabled' => 'true' });
	};

# The first and last pages, and those around the current one
my %show = ( 1 => 1, $pages => 1 );
for(my $p=$page-$window; $p<=$page+$window; $p++) {
	$show{$p} = 1 if ($p >= 1 && $p <= $pages);
	}
my $body = "";
my $prev_icon = &ui_svg_icon('chevron-left');
my $next_icon = &ui_svg_icon('chevron-right');
$body .= $page > 1 ?
	&$link($page-1, $prev_icon, 'ui_pager_prev',
	       $text{'ui_pager_prev'} || 'Previous page') :
	&$dead($prev_icon, 'ui_pager_prev');
my $prev = 0;
foreach my $p (sort { $a <=> $b } keys %show) {
	if ($prev && $p - $prev == 2) {
		# A single page left out is shown rather than a gap
		$body .= &$link($prev+1, $prev+1);
		}
	elsif ($prev && $p - $prev > 2) {
		$body .= &ui_tag('span', '&hellip;',
			{ 'class' => 'ui_pager_gap', 'aria-hidden' => 'true' });
		}
	if ($p == $page) {
		$body .= &ui_tag('span', $p,
			{ 'class' => 'ui_pager_link ui_pager_current',
			  'aria-current' => 'page' });
		}
	else {
		$body .= &$link($p, $p);
		}
	$prev = $p;
	}
$body .= $page < $pages ?
	&$link($page+1, $next_icon, 'ui_pager_next',
	       $text{'ui_pager_next'} || 'Next page') :
	&$dead($next_icon, 'ui_pager_next');
return &ui_page_assets().&ui_tag('nav', $body, &_ui_attrs({
	'class' => &_ui_class('ui_pager', $opts->{'class'}),
	'id' => $opts->{'id'},
	'aria-label' => defined($opts->{'label'}) ? $opts->{'label'} :
			$text{'ui_pager'} || 'Pages' }));
}

1;
