%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Parser: OpenAIRE (oai_openaire) parsed XML → imo_record.
%%%
%%% Accepts root element: <oaire:resource>.
%%% Handles: datacite:identifier, datacite:alternateIdentifiers,
%%% datacite:creators, datacite:contributors, datacite:titles,
%%% datacite:publisher, datacite:publicationYear,
%%% dc:language, datacite:dates, datacite:subjects,
%%% datacite:descriptions, datacite:relatedIdentifiers, datacite:formats,
%%% oaire:resourceType, datacite:rights, oaire:file.
%%%
%%% OpenAIRE uses a mix of datacite:, dc:, and oaire: namespaces.
%%% @end
%%%-------------------------------------------------------------------
-module(imo_openaire_parser).
-author("Adam Bista").

-include("metadata/imo.hrl").
-include_lib("xmerl/include/xmerl.hrl").

-export([parse/1]).


-spec parse(#xmlElement{}) -> {ok, #imo_record{}} | {error, invalid_metadata}.
parse(#xmlElement{name = 'oaire:resource', content = Content}) ->
    Imo = lists:foldl(fun process_openaire_child/2, #imo_record{source_schema = openaire}, Content),
    {ok, Imo};
parse(_) ->
    {error, invalid_metadata}.


%%%===================================================================
%%% Top-level children of <oaire:resource>
%%%===================================================================

%% @private
-spec process_openaire_child(term(), #imo_record{}) -> #imo_record{}.

%% <datacite:identifier identifierType="DOI">10.1234/test</datacite:identifier>
process_openaire_child(#xmlElement{name = 'datacite:identifier', attributes = Attrs, content = TC}, Imo) ->
    Type = get_attr_value(identifierType, Attrs),
    Imo#imo_record{identifiers = Imo#imo_record.identifiers ++ [
        #imo_identifier{value = extract_text(TC), type = Type, is_primary = true}
    ]};

%% <datacite:alternateIdentifiers>...</datacite:alternateIdentifiers>
process_openaire_child(#xmlElement{name = 'datacite:alternateIdentifiers', content = Children}, Imo) ->
    AltIds = lists:foldl(fun
        (#xmlElement{name = 'datacite:alternateIdentifier', attributes = Attrs, content = TC}, Acc) ->
            Type = get_attr_value(alternateIdentifierType, Attrs),
            Acc ++ [#imo_identifier{value = extract_text(TC), type = Type, is_primary = false}];
        (_, Acc) ->
            Acc
    end, [], Children),
    Imo#imo_record{identifiers = Imo#imo_record.identifiers ++ AltIds};

%% <datacite:titles>...</datacite:titles>
%% TODO: titles with titleType="AlternativeTitle" should go to alternative_titles
process_openaire_child(#xmlElement{name = 'datacite:titles', content = Children}, Imo) ->
    Titles = lists:foldl(fun
        (#xmlElement{name = 'datacite:title', content = TC}, Acc) ->
            Acc ++ [#imo_title{value = extract_text(TC)}];
        (_, Acc) ->
            Acc
    end, [], Children),
    Imo#imo_record{titles = Imo#imo_record.titles ++ Titles};

%% <datacite:creators>...</datacite:creators>
process_openaire_child(#xmlElement{name = 'datacite:creators', content = Children}, Imo) ->
    Creators = lists:foldl(fun
        (#xmlElement{name = 'datacite:creator', content = CreatorChildren}, Acc) ->
            Acc ++ [parse_openaire_creator(CreatorChildren)];
        (_, Acc) ->
            Acc
    end, [], Children),
    Imo#imo_record{creators = Imo#imo_record.creators ++ Creators};

%% <dc:language>eng</dc:language>
process_openaire_child(#xmlElement{name = 'dc:language', content = TC}, Imo) ->
    Imo#imo_record{languages = Imo#imo_record.languages ++ [extract_text(TC)]};

%% <datacite:dates>...</datacite:dates>
process_openaire_child(#xmlElement{name = 'datacite:dates', content = Children}, Imo) ->
    Dates = lists:foldl(fun
        (#xmlElement{name = 'datacite:date', attributes = Attrs, content = TC}, Acc) ->
            DateType = get_attr_value(dateType, Attrs),
            Acc ++ [#imo_date{value = extract_text(TC), date_type = DateType}];
        (_, Acc) ->
            Acc
    end, [], Children),
    Imo#imo_record{dates = Imo#imo_record.dates ++ Dates};

%% <oaire:resourceType resourceTypeGeneral="literature" uri="...">report</oaire:resourceType>
process_openaire_child(#xmlElement{name = 'oaire:resourceType', attributes = Attrs, content = TC}, Imo) ->
    General = get_attr_value(resourceTypeGeneral, Attrs),
    Uri = get_attr_value(uri, Attrs),
    Value = case extract_text(TC) of
        <<>> -> undefined;
        V -> V
    end,
    Imo#imo_record{resource_type = #imo_resource_type{value = Value, general = General, uri = Uri}};

%% <datacite:rights rightsURI="...">open access</datacite:rights>
process_openaire_child(#xmlElement{name = 'datacite:rights', attributes = Attrs, content = TC}, Imo) ->
    Uri = get_attr_value(rightsURI, Attrs),
    Text = case extract_text(TC) of
        <<>> -> undefined;
        V -> V
    end,
    Imo#imo_record{rights = Imo#imo_record.rights ++ [
        #imo_rights{text = Text, uri = Uri}
    ]};

%% <datacite:descriptions>...</datacite:descriptions>
process_openaire_child(#xmlElement{name = 'datacite:descriptions', content = Children}, Imo) ->
    Descs = lists:foldl(fun
        (#xmlElement{name = 'datacite:description', attributes = Attrs, content = TC}, Acc) ->
            DescType = get_attr_value(descriptionType, Attrs),
            Acc ++ [#imo_description{value = extract_text(TC), description_type = DescType}];
        (_, Acc) ->
            Acc
    end, [], Children),
    Imo#imo_record{descriptions = Imo#imo_record.descriptions ++ Descs};

%% <datacite:subjects>...</datacite:subjects>
process_openaire_child(#xmlElement{name = 'datacite:subjects', content = Children}, Imo) ->
    Subjects = lists:foldl(fun
        (#xmlElement{name = 'datacite:subject', content = TC}, Acc) ->
            case extract_text(TC) of
                <<>> -> Acc;
                V    -> Acc ++ [V]
            end;
        (_, Acc) ->
            Acc
    end, [], Children),
    Imo#imo_record{subjects = Imo#imo_record.subjects ++ Subjects};

%% <datacite:contributors>...</datacite:contributors>
process_openaire_child(#xmlElement{name = 'datacite:contributors', content = Children}, Imo) ->
    Contributors = lists:foldl(fun
        (#xmlElement{name = 'datacite:contributor', content = ContribChildren}, Acc) ->
            Acc ++ [parse_openaire_contributor(ContribChildren)];
        (_, Acc) ->
            Acc
    end, [], Children),
    Imo#imo_record{contributors = Imo#imo_record.contributors ++ Contributors};

%% <datacite:relatedIdentifiers>...</datacite:relatedIdentifiers>
%% IsPartOf → is_part_of; all other relation types → relations.
process_openaire_child(#xmlElement{name = 'datacite:relatedIdentifiers', content = Children}, Imo) ->
    {IsPartOfs, Relations} = lists:foldl(fun
        (#xmlElement{name = 'datacite:relatedIdentifier', attributes = Attrs, content = TC}, {POAcc, RAcc}) ->
            RelationType = get_attr_value(relationType, Attrs),
            case extract_text(TC) of
                <<>>  -> {POAcc, RAcc};
                Value ->
                    case RelationType of
                        <<"IsPartOf">> -> {POAcc ++ [Value], RAcc};
                        _              -> {POAcc, RAcc ++ [Value]}
                    end
            end;
        (_, Acc) ->
            Acc
    end, {[], []}, Children),
    Imo1 = Imo#imo_record{is_part_of = Imo#imo_record.is_part_of ++ IsPartOfs},
    Imo1#imo_record{relations = Imo1#imo_record.relations ++ Relations};

%% <datacite:formats>...</datacite:formats>
process_openaire_child(#xmlElement{name = 'datacite:formats', content = Children}, Imo) ->
    Formats = lists:foldl(fun
        (#xmlElement{name = 'datacite:format', content = TC}, Acc) ->
            case extract_text(TC) of
                <<>> -> Acc;
                V    -> Acc ++ [V]
            end;
        (_, Acc) ->
            Acc
    end, [], Children),
    Imo#imo_record{formats = Imo#imo_record.formats ++ Formats};

%% <datacite:publisher>Publisher Name</datacite:publisher>
process_openaire_child(#xmlElement{name = 'datacite:publisher', content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V    -> Imo#imo_record{publishers = Imo#imo_record.publishers ++ [V]}
    end;

%% <datacite:publicationYear>2025</datacite:publicationYear>
process_openaire_child(#xmlElement{name = 'datacite:publicationYear', content = TC}, Imo) ->
    Imo#imo_record{publication_year = extract_text(TC)};

%% <oaire:file mimeType="...">https://url-to-file</oaire:file>
process_openaire_child(#xmlElement{name = 'oaire:file', content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        Url  ->
            Imo#imo_record{content_urls = Imo#imo_record.content_urls ++ [
                #imo_content_url{url = Url}
            ]}
    end;

%% Ignore unknown elements and whitespace
process_openaire_child(_, Imo) ->
    Imo.


%%%===================================================================
%%% Helpers
%%%===================================================================

%% @private
-spec parse_openaire_creator([term()]) -> #imo_agent{}.
parse_openaire_creator(Children) ->
    lists:foldl(fun
        (#xmlElement{name = 'datacite:creatorName', attributes = Attrs, content = TC}, Agent) ->
            NameType = get_attr_value(nameType, Attrs),
            Agent#imo_agent{name = extract_text(TC), name_type = NameType};
        (#xmlElement{name = 'datacite:familyName', content = TC}, Agent) ->
            Agent#imo_agent{family_name = extract_text(TC)};
        (#xmlElement{name = 'datacite:givenName', content = TC}, Agent) ->
            Agent#imo_agent{given_name = extract_text(TC)};
        (#xmlElement{name = 'datacite:affiliation', content = TC}, Agent) ->
            Agent#imo_agent{affiliation = extract_text(TC)};
        (_, Agent) ->
            Agent
    end, #imo_agent{name = <<>>}, Children).

%% @private
-spec parse_openaire_contributor([term()]) -> #imo_agent{}.
parse_openaire_contributor(Children) ->
    lists:foldl(fun
        (#xmlElement{name = 'datacite:contributorName', attributes = Attrs, content = TC}, Agent) ->
            NameType = get_attr_value(nameType, Attrs),
            Agent#imo_agent{name = extract_text(TC), name_type = NameType};
        (#xmlElement{name = 'datacite:familyName', content = TC}, Agent) ->
            Agent#imo_agent{family_name = extract_text(TC)};
        (#xmlElement{name = 'datacite:givenName', content = TC}, Agent) ->
            Agent#imo_agent{given_name = extract_text(TC)};
        (#xmlElement{name = 'datacite:affiliation', content = TC}, Agent) ->
            Agent#imo_agent{affiliation = extract_text(TC)};
        (_, Agent) ->
            Agent
    end, #imo_agent{name = <<>>}, Children).


%% @private
-spec get_attr_value(atom(), [#xmlAttribute{}]) -> undefined | binary().
get_attr_value(Name, Attrs) ->
    case lists:keyfind(Name, #xmlAttribute.name, Attrs) of
        #xmlAttribute{value = Value} -> list_to_binary(Value);
        false -> undefined
    end.


%% @private
-spec extract_text([term()]) -> binary().
extract_text(Content) ->
    list_to_binary(lists:flatten([
        V || #xmlText{value = V} <- Content
    ])).
