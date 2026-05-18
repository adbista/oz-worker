%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Parser: DataCite (oai_datacite) parsed XML -> imo_record.
%%%
%%% Accepts root element: <resource>.
%%% Handles: identifier, alternateIdentifiers, creators, contributors,
%%% titles, publisher, publicationYear, dates, resourceType, descriptions,
%%% subjects, language, relatedIdentifiers, formats, rightsList,
%%% geoLocations, sizes, fundingReferences.
%%%
%%% Handler functions (handle_*) are exported for reuse by the OpenAIRE
%%% parser, which shares the same DataCite element structure under a
%%% datacite: namespace prefix. The parse_agent/2 and
%%% parse_funding_reference/2 helpers are also exported.
%%% @end
%%%-------------------------------------------------------------------
-module(imo_datacite_parser).
-author("Adam Bista").

-include("metadata/imo.hrl").
-include_lib("xmerl/include/xmerl.hrl").

-import(imo_parser_helpers, [extract_text/1, get_attr_value/2]).

-export([parse/1]).

%% Reusable handlers - parameterized by child element name atoms so that
%% the OpenAIRE parser (datacite: namespace prefix) can delegate here.
-export([
    parse_agent/2,
    parse_funding_reference/2,
    handle_identifier/3,
    handle_alt_identifiers/3,
    handle_titles/3,
    handle_creators/4,
    handle_contributors/4,
    handle_publisher/3,
    handle_publication_year/2,
    handle_language/2,
    handle_dates/3,
    handle_resource_type/3,
    handle_descriptions/3,
    handle_subjects/3,
    handle_related_identifiers/3,
    handle_formats/3,
    handle_sizes/3,
    handle_rights_list/3,
    handle_rights_element/3,
    handle_funding_refs/4
]).


-spec parse(#xmlElement{}) -> {ok, #imo_record{}} | {error, invalid_metadata}.
parse(#xmlElement{name = resource, content = Content}) ->
    Imo = lists:foldl(fun process_resource_child/2, #imo_record{source_schema = datacite}, Content),
    {ok, Imo};
parse(_) ->
    {error, invalid_metadata}.


%%%===================================================================
%%% Top-level children of <resource>
%%%===================================================================

%% @private
-spec process_resource_child(term(), #imo_record{}) -> #imo_record{}.

%% <identifier identifierType="DOI">10.1234/test</identifier>
process_resource_child(#xmlElement{name = identifier, attributes = Attrs, content = TC}, Imo) ->
    handle_identifier(Attrs, TC, Imo);

%% <alternateIdentifiers>
%%   <alternateIdentifier alternateIdentifierType="URL">
%%     https://example.org/resource/123
%%   </alternateIdentifier>
%% </alternateIdentifiers>
process_resource_child(#xmlElement{name = alternateIdentifiers, content = Children}, Imo) ->
    handle_alt_identifiers(Children, alternateIdentifier, Imo);

%% <creators>
%%   <creator>
%%     <creatorName nameType="Personal">Kowalski, Jan</creatorName>
%%     <givenName>Jan</givenName>
%%     <familyName>Kowalski</familyName>
%%     <nameIdentifier nameIdentifierScheme="ORCID"
%%                     schemeURI="https://orcid.org">
%%       https://orcid.org/0000-0002-1825-0097
%%     </nameIdentifier>
%%     <affiliation affiliationIdentifier="https://ror.org/04m7fg108"
%%                  affiliationIdentifierScheme="ROR">
%%       AGH University of Krakow
%%     </affiliation>
%%   </creator>
%% </creators>
process_resource_child(#xmlElement{name = creators, content = Children}, Imo) ->
    handle_creators(Children, creator, #{
        name => creatorName, family => familyName, given => givenName,
        affiliation => affiliation, name_id => nameIdentifier
    }, Imo);

%% <titles>
%%   <title xml:lang="en">Main Title</title>
%%   <title xml:lang="de" titleType="AlternativeTitle">Alt Title</title>
%% </titles>
%% All titles are preserved (including titleType/xml:lang).
process_resource_child(#xmlElement{name = titles, content = Children}, Imo) ->
    handle_titles(Children, title, Imo);

%% <publisher xml:lang="en"
%%            publisherIdentifier="https://ror.org/..."
%%            publisherIdentifierScheme="ROR"
%%            schemeURI="https://ror.org">
%%   Onedata
%% </publisher>
process_resource_child(#xmlElement{name = publisher, attributes = Attrs, content = TC}, Imo) ->
    handle_publisher(Attrs, TC, Imo);

%% <publicationYear>2025</publicationYear>
process_resource_child(#xmlElement{name = publicationYear, content = TC}, Imo) ->
    handle_publication_year(TC, Imo);

%% <dates>
%%   <date dateType="Issued">2024-06-15</date>
%%   <date dateType="Created">2024-01-01</date>
%% </dates>
process_resource_child(#xmlElement{name = dates, content = Children}, Imo) ->
    handle_dates(Children, date, Imo);

%% <resourceType resourceTypeGeneral="Software">Dataset</resourceType>
process_resource_child(#xmlElement{name = resourceType, attributes = Attrs, content = TC}, Imo) ->
    handle_resource_type(Attrs, TC, Imo);

%% <descriptions>
%%   <description descriptionType="Abstract" xml:lang="en">
%%     This dataset contains...
%%   </description>
%% </descriptions>
%% All descriptions are preserved (including descriptionType/xml:lang).
process_resource_child(#xmlElement{name = descriptions, content = Children}, Imo) ->
    handle_descriptions(Children, description, Imo);

%% <subjects>
%%   <subject subjectScheme="LCSH"
%%            schemeURI="http://id.loc.gov/authorities/subjects"
%%            valueURI="http://id.loc.gov/authorities/subjects/sh85026371"
%%            xml:lang="en">
%%     Computer security
%%   </subject>
%% </subjects>
process_resource_child(#xmlElement{name = subjects, content = Children}, Imo) ->
    handle_subjects(Children, subject, Imo);

%% <contributors>
%%   <contributor contributorType="Editor">
%%     <contributorName nameType="Personal">Smith, John</contributorName>
%%     <givenName>John</givenName>
%%     <familyName>Smith</familyName>
%%   </contributor>
%% </contributors>
process_resource_child(#xmlElement{name = contributors, content = Children}, Imo) ->
    handle_contributors(Children, contributor, #{
        name => contributorName, family => familyName, given => givenName,
        affiliation => affiliation, name_id => nameIdentifier
    }, Imo);

%% <language>en</language>
process_resource_child(#xmlElement{name = language, content = TC}, Imo) ->
    handle_language(TC, Imo);

%% <relatedIdentifiers>
%%   <relatedIdentifier relatedIdentifierType="DOI"
%%                      relationType="IsPartOf">
%%     10.5281/zenodo.1234567
%%   </relatedIdentifier>
%% </relatedIdentifiers>
process_resource_child(#xmlElement{name = relatedIdentifiers, content = Children}, Imo) ->
    handle_related_identifiers(Children, relatedIdentifier, Imo);

%% <formats>
%%   <format>application/json</format>
%%   <format>text/csv</format>
%% </formats>
process_resource_child(#xmlElement{name = formats, content = Children}, Imo) ->
    handle_formats(Children, format, Imo);

%% <rightsList>
%%   <rights rightsURI="https://creativecommons.org/licenses/by/4.0/"
%%           xml:lang="en">
%%     Creative Commons Attribution 4.0 International
%%   </rights>
%% </rightsList>
process_resource_child(#xmlElement{name = rightsList, content = Children}, Imo) ->
    handle_rights_list(Children, rights, Imo);

%% <sizes>
%%   <size>3.5 MB</size>
%%   <size>256 pages</size>
%% </sizes>
process_resource_child(#xmlElement{name = sizes, content = Children}, Imo) ->
    handle_sizes(Children, size, Imo);

%% <geoLocations>
%%   <geoLocation>
%%     <geoLocationPlace>Kraków, Poland</geoLocationPlace>
%%     <geoLocationPoint>
%%       <pointLatitude>50.0614</pointLatitude>
%%       <pointLongitude>19.9383</pointLongitude>
%%     </geoLocationPoint>
%%   </geoLocation>
%% </geoLocations>
process_resource_child(#xmlElement{name = geoLocations, content = Children}, Imo) ->
    handle_geo_locations(Children, Imo);

%% <fundingReferences>
%%   <fundingReference>
%%     <funderName>European Commission</funderName>
%%     <funderIdentifier funderIdentifierType="Crossref Funder ID">
%%       https://doi.org/10.13039/501100000780
%%     </funderIdentifier>
%%     <awardNumber awardURI="https://cordis.europa.eu/project/id/101017536">
%%       101017536
%%     </awardNumber>
%%     <awardTitle>EUreka3D</awardTitle>
%%   </fundingReference>
%% </fundingReferences>
process_resource_child(#xmlElement{name = fundingReferences, content = Children}, Imo) ->
    handle_funding_refs(Children, fundingReference, #{
        funder_name => funderName, funder_id => funderIdentifier,
        award_number => awardNumber, award_title => awardTitle
    }, Imo);

%% Ignore unknown elements and whitespace
process_resource_child(_, Imo) ->
    Imo.


%%%===================================================================
%%% Reusable handler functions
%%%===================================================================

%% @doc Handles a primary identifier element.
-spec handle_identifier([#xmlAttribute{}], [term()], #imo_record{}) -> #imo_record{}.
handle_identifier(Attrs, TC, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V ->
            Type = get_attr_value(identifierType, Attrs),
            Imo#imo_record{identifiers = [
                #imo_identifier{value = V, type = Type, is_primary = true}
                | Imo#imo_record.identifiers
            ]}
    end.

%% @doc Handles alternate identifiers wrapper.
%% ChildElem: alternateIdentifier | 'datacite:alternateIdentifier'
-spec handle_alt_identifiers([term()], atom(), #imo_record{}) -> #imo_record{}.
handle_alt_identifiers(Children, ChildElem, Imo) ->
    Imo#imo_record{identifiers = lists:foldl(fun
        (#xmlElement{name = N, attributes = Attrs, content = TC}, Acc) when N =:= ChildElem ->
            case extract_text(TC) of
                <<>> -> Acc;
                V ->
                    Type = get_attr_value(alternateIdentifierType, Attrs),
                    [#imo_identifier{value = V, type = Type, is_primary = false} | Acc]
            end;
        (_, Acc) -> Acc
    end, Imo#imo_record.identifiers, Children)}.

%% @doc Handles titles wrapper - keeps all title entries in source order.
%% TitleElem: title | 'datacite:title'
-spec handle_titles([term()], atom(), #imo_record{}) -> #imo_record{}.
handle_titles(Children, TitleElem, Imo) ->
    ParsedTitles = lists:filtermap(fun
        (#xmlElement{name = N, attributes = Attrs, content = TC}) when N =:= TitleElem ->
            case extract_text(TC) of
                <<>> -> false;
                V ->
                    {true, #imo_title{
                        value = V,
                        lang = get_attr_value('xml:lang', Attrs),
                        title_type = get_attr_value(titleType, Attrs)
                    }}
            end;
        (_) -> false
    end, Children),
    case ParsedTitles of
        [] -> Imo;
        _ -> Imo#imo_record{titles = Imo#imo_record.titles ++ ParsedTitles}
    end.

%% @doc Handles creators wrapper.
%% CreatorElem: creator | 'datacite:creator'
%% AgentElemNames: element name mapping for parse_agent/2.
-spec handle_creators([term()], atom(), map(), #imo_record{}) -> #imo_record{}.
handle_creators(Children, CreatorElem, AgentElemNames, Imo) ->
    Imo#imo_record{creators = lists:foldl(fun
        (#xmlElement{name = N, content = CC}, Acc) when N =:= CreatorElem ->
            [parse_agent(CC, AgentElemNames) | Acc];
        (_, Acc) -> Acc
    end, Imo#imo_record.creators, Children)}.

%% @doc Handles contributors wrapper.
%% ContribElem: contributor | 'datacite:contributor'
-spec handle_contributors([term()], atom(), map(), #imo_record{}) -> #imo_record{}.
handle_contributors(Children, ContribElem, AgentElemNames, Imo) ->
    Imo#imo_record{contributors = lists:foldl(fun
        (#xmlElement{name = N, attributes = Attrs, content = CC}, Acc) when N =:= ContribElem ->
            ContribType = get_attr_value(contributorType, Attrs),
            Agent = parse_agent(CC, AgentElemNames),
            [Agent#imo_agent{contributor_type = ContribType} | Acc];
        (_, Acc) -> Acc
    end, Imo#imo_record.contributors, Children)}.

%% @doc Handles publisher element (with optional identifier attributes).
-spec handle_publisher([#xmlAttribute{}], [term()], #imo_record{}) -> #imo_record{}.
handle_publisher(Attrs, TC, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V ->
            PubId = get_attr_value(publisherIdentifier, Attrs),
            PubIdScheme = get_attr_value(publisherIdentifierScheme, Attrs),
            PubSchemeUri = get_attr_value(schemeURI, Attrs),
            Ids = case PubId of
                undefined -> [];
                _ -> [#imo_agent_identifier{
                    value = PubId, scheme = PubIdScheme, scheme_uri = PubSchemeUri
                }]
            end,
            Imo#imo_record{publishers = [
                #imo_agent{name = V, identifiers = Ids}
                | Imo#imo_record.publishers
            ]}
    end.

%% @doc Handles publicationYear element.
-spec handle_publication_year([term()], #imo_record{}) -> #imo_record{}.
handle_publication_year(TC, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V -> Imo#imo_record{publication_year = V}
    end.

%% @doc Handles language element.
-spec handle_language([term()], #imo_record{}) -> #imo_record{}.
handle_language(TC, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V -> Imo#imo_record{languages = [#imo_term{value = V} | Imo#imo_record.languages]}
    end.

%% @doc Handles dates wrapper.
%% DateElem: date | 'datacite:date'
-spec handle_dates([term()], atom(), #imo_record{}) -> #imo_record{}.
handle_dates(Children, DateElem, Imo) ->
    Imo#imo_record{dates = lists:foldl(fun
        (#xmlElement{name = N, attributes = Attrs, content = TC}, Acc) when N =:= DateElem ->
            case extract_text(TC) of
                <<>> -> Acc;
                V -> [#imo_date{value = V, date_type = get_attr_value(dateType, Attrs)} | Acc]
            end;
        (_, Acc) -> Acc
    end, Imo#imo_record.dates, Children)}.

%% @doc Handles resourceType element (with optional uri attribute for OpenAIRE).
-spec handle_resource_type([#xmlAttribute{}], [term()], #imo_record{}) -> #imo_record{}.
handle_resource_type(Attrs, TC, Imo) ->
    General = get_attr_value(resourceTypeGeneral, Attrs),
    Uri = get_attr_value(uri, Attrs),
    Value = case extract_text(TC) of <<>> -> undefined; V -> V end,
    Imo#imo_record{resource_types = [
        #imo_resource_type{value = Value, general = General, uri = Uri}
        | Imo#imo_record.resource_types
    ]}.

%% @doc Handles descriptions wrapper - keeps all descriptions in source order.
%% DescElem: description | 'datacite:description'
-spec handle_descriptions([term()], atom(), #imo_record{}) -> #imo_record{}.
handle_descriptions(Children, DescElem, Imo) ->
    ParsedDescs = lists:filtermap(fun
        (#xmlElement{name = N, attributes = Attrs, content = TC}) when N =:= DescElem ->
            case extract_text(TC) of
                <<>> -> false;
                V ->
                    {true, #imo_description{
                        value = V,
                        description_type = get_attr_value(descriptionType, Attrs),
                        lang = get_attr_value('xml:lang', Attrs)
                    }}
            end;
        (_) -> false
    end, Children),
    case ParsedDescs of
        [] -> Imo;
        _ -> Imo#imo_record{descriptions = Imo#imo_record.descriptions ++ ParsedDescs}
    end.

%% @doc Handles subjects wrapper.
%% SubjectElem: subject | 'datacite:subject'
-spec handle_subjects([term()], atom(), #imo_record{}) -> #imo_record{}.
handle_subjects(Children, SubjectElem, Imo) ->
    Imo#imo_record{subjects = lists:foldl(fun
        (#xmlElement{name = N, attributes = Attrs, content = TC}, Acc) when N =:= SubjectElem ->
            case extract_text(TC) of
                <<>> -> Acc;
                V -> [#imo_subject{
                    value = V,
                    lang = get_attr_value('xml:lang', Attrs),
                    scheme = get_attr_value(subjectScheme, Attrs),
                    scheme_uri = get_attr_value(schemeURI, Attrs),
                    value_uri = get_attr_value(valueURI, Attrs)
                } | Acc]
            end;
        (_, Acc) -> Acc
    end, Imo#imo_record.subjects, Children)}.

%% @doc Handles relatedIdentifiers wrapper.
%% ChildElem: relatedIdentifier | 'datacite:relatedIdentifier'
-spec handle_related_identifiers([term()], atom(), #imo_record{}) -> #imo_record{}.
handle_related_identifiers(Children, ChildElem, Imo) ->
    Imo#imo_record{relations = lists:foldl(fun
        (#xmlElement{name = N, attributes = Attrs, content = TC}, Acc) when N =:= ChildElem ->
            case extract_text(TC) of
                <<>> -> Acc;
                Value ->
                    [#imo_related_resource{
                        value = Value,
                        identifier_type = get_attr_value(relatedIdentifierType, Attrs),
                        relation_type = get_attr_value(relationType, Attrs)
                    } | Acc]
            end;
        (_, Acc) -> Acc
    end, Imo#imo_record.relations, Children)}.

%% @doc Handles formats wrapper.
%% FormatElem: format | 'datacite:format'
-spec handle_formats([term()], atom(), #imo_record{}) -> #imo_record{}.
handle_formats(Children, FormatElem, Imo) ->
    Imo#imo_record{formats = lists:foldl(fun
        (#xmlElement{name = N, content = TC}, Acc) when N =:= FormatElem ->
            case extract_text(TC) of
                <<>> -> Acc;
                V -> [#imo_term{value = V} | Acc]
            end;
        (_, Acc) -> Acc
    end, Imo#imo_record.formats, Children)}.

%% @doc Handles sizes wrapper.
%% SizeElem: size | 'datacite:size'
-spec handle_sizes([term()], atom(), #imo_record{}) -> #imo_record{}.
handle_sizes(Children, SizeElem, Imo) ->
    Imo#imo_record{sizes = lists:foldl(fun
        (#xmlElement{name = N, content = TC}, Acc) when N =:= SizeElem ->
            case extract_text(TC) of
                <<>> -> Acc;
                V -> [V | Acc]
            end;
        (_, Acc) -> Acc
    end, Imo#imo_record.sizes, Children)}.

%% @doc Handles rightsList wrapper with child rights elements.
%% RightsElem: rights
%%
%% A child <rights> element is classified as a license (and appended to
%% Imo#imo_record.licenses) when ANY of the following holds:
%%   - it carries a `rightsIdentifier` attribute (DataCite 4.4 license model,
%%     usually with rightsIdentifierScheme="SPDX"); OR
%%   - its `rightsURI` matches a well-known license URL pattern
%%     (creativecommons.org/licenses, creativecommons.org/publicdomain,
%%     opensource.org/licenses, spdx.org/licenses).
%% Otherwise it is treated as a generic rights statement.
-spec handle_rights_list([term()], atom(), #imo_record{}) -> #imo_record{}.
handle_rights_list(Children, RightsElem, Imo) ->
    lists:foldl(fun
        (#xmlElement{name = N, attributes = Attrs, content = TC}, Acc)
                when N =:= RightsElem ->
            classify_and_append_rights(Attrs, TC, Acc);
        (_, Acc) -> Acc
    end, Imo, Children).

%% @doc Handles a single rights element (OpenAIRE: no rightsList wrapper).
%% Same license-vs-rights classification as handle_rights_list/3.
-spec handle_rights_element([#xmlAttribute{}], [term()], #imo_record{}) -> #imo_record{}.
handle_rights_element(Attrs, TC, Imo) ->
    classify_and_append_rights(Attrs, TC, Imo).

%% @private
%% @doc Classifies a single DataCite/OpenAIRE <rights> element as either a
%% license or a rights statement and prepends it to the appropriate list.
-spec classify_and_append_rights([#xmlAttribute{}], [term()], #imo_record{}) ->
    #imo_record{}.
classify_and_append_rights(Attrs, TC, Imo) ->
    Uri = get_attr_value(rightsURI, Attrs),
    Lang = get_attr_value('xml:lang', Attrs),
    Text = case extract_text(TC) of <<>> -> undefined; V -> V end,
    Identifier = get_attr_value(rightsIdentifier, Attrs),
    Scheme = get_attr_value(rightsIdentifierScheme, Attrs),
    case {Uri, Text, Identifier} of
        {undefined, undefined, undefined} ->
            Imo;
        _ ->
            case is_license(Uri, Identifier) of
                true ->
                    License = #imo_license{
                        name = Text,
                        uri = Uri,
                        identifier = Identifier,
                        scheme = Scheme,
                        lang = Lang
                    },
                    Imo#imo_record{licenses = [License | Imo#imo_record.licenses]};
                false ->
                    Rights = #imo_rights{uri = Uri, text = Text, lang = Lang},
                    Imo#imo_record{rights = [Rights | Imo#imo_record.rights]}
            end
    end.

%% @private
%% @doc Returns true when the (Uri, Identifier) pair clearly identifies
%% a license rather than a generic rights statement.
-spec is_license(undefined | binary(), undefined | binary()) -> boolean().
is_license(_Uri, Identifier) when is_binary(Identifier), Identifier =/= <<>> ->
    true;
is_license(Uri, _Identifier) when is_binary(Uri) ->
    LowerUri = string:lowercase(Uri),
    lists:any(fun(Pattern) ->
        binary:match(LowerUri, Pattern) =/= nomatch
    end, [
        <<"creativecommons.org/licenses">>,
        <<"creativecommons.org/publicdomain">>,
        <<"opensource.org/licenses">>,
        <<"spdx.org/licenses">>
    ]);
is_license(_, _) ->
    false.

%% @doc Handles fundingReferences wrapper.
%% FRChildElem: fundingReference | 'oaire:fundingReference'
%% FRElemNames: element name mapping for parse_funding_reference/2.
-spec handle_funding_refs([term()], atom(), map(), #imo_record{}) -> #imo_record{}.
handle_funding_refs(Children, FRChildElem, FRElemNames, Imo) ->
    Imo#imo_record{funding_references = lists:foldl(fun
        (#xmlElement{name = N, content = FRChildren}, Acc) when N =:= FRChildElem ->
            [parse_funding_reference(FRChildren, FRElemNames) | Acc];
        (_, Acc) -> Acc
    end, Imo#imo_record.funding_references, Children)}.


%%%===================================================================
%%% Agent and funding reference parsers
%%%===================================================================

%% @doc Parses a structured agent (creator/contributor) from XML children.
%%
%% ElemNames maps logical roles to namespace-specific element atoms.
%% DataCite example:
%%   #{name => creatorName, family => familyName, given => givenName,
%%     affiliation => affiliation, name_id => nameIdentifier}
%%
%% OpenAIRE example:
%%   #{name => 'datacite:creatorName', family => 'datacite:familyName',
%%     given => 'datacite:givenName', affiliation => 'datacite:affiliation',
%%     name_id => 'datacite:nameIdentifier'}
-spec parse_agent([term()], #{atom() => atom()}) -> #imo_agent{}.
parse_agent(Children, ElemNames) ->
    #{name := NameElem, family := FamilyElem, given := GivenElem,
      affiliation := AffElem, name_id := NameIdElem} = ElemNames,
    lists:foldl(fun
        (#xmlElement{name = N, attributes = Attrs, content = TC}, Agent) when N =:= NameElem ->
            NameType = get_attr_value(nameType, Attrs),
            Agent#imo_agent{name = extract_text(TC), name_type = NameType};
        (#xmlElement{name = N, content = TC}, Agent) when N =:= FamilyElem ->
            Agent#imo_agent{family_name = extract_text(TC)};
        (#xmlElement{name = N, content = TC}, Agent) when N =:= GivenElem ->
            Agent#imo_agent{given_name = extract_text(TC)};
        (#xmlElement{name = N, attributes = Attrs, content = TC}, Agent) when N =:= AffElem ->
            case extract_text(TC) of
                <<>> -> Agent;
                Name ->
                    Aff = #imo_affiliation{
                        name = Name,
                        identifier = get_attr_value(affiliationIdentifier, Attrs),
                        identifier_scheme = get_attr_value(affiliationIdentifierScheme, Attrs),
                        scheme_uri = get_attr_value(schemeURI, Attrs)
                    },
                    Agent#imo_agent{affiliations = [Aff | Agent#imo_agent.affiliations]}
            end;
        (#xmlElement{name = N, attributes = Attrs, content = TC}, Agent) when N =:= NameIdElem ->
            case extract_text(TC) of
                <<>> -> Agent;
                IdVal ->
                    Id = #imo_agent_identifier{
                        value = IdVal,
                        scheme = get_attr_value(nameIdentifierScheme, Attrs),
                        scheme_uri = get_attr_value(schemeURI, Attrs)
                    },
                    Agent#imo_agent{identifiers = [Id | Agent#imo_agent.identifiers]}
            end;
        (_, Agent) ->
            Agent
    end, #imo_agent{name = <<>>}, Children).

%% @doc Parses a funding reference from XML children.
%%
%% ElemNames maps logical field names to namespace-specific element atoms.
%% DataCite example:
%%   #{funder_name => funderName, funder_id => funderIdentifier,
%%     award_number => awardNumber, award_title => awardTitle}
%%
%% OpenAIRE example:
%%   #{funder_name => 'oaire:funderName', funder_id => 'oaire:funderIdentifier',
%%     award_number => 'oaire:awardNumber', award_title => 'oaire:awardTitle'}
-spec parse_funding_reference([term()], #{atom() => atom()}) -> #imo_funding_reference{}.
parse_funding_reference(Children, ElemNames) ->
    #{funder_name := FunderNameElem, funder_id := FunderIdElem,
      award_number := AwardNumElem, award_title := AwardTitleElem} = ElemNames,
    lists:foldl(fun
        (#xmlElement{name = N, content = TC}, FR) when N =:= FunderNameElem ->
            FR#imo_funding_reference{funder_name = extract_text(TC)};
        (#xmlElement{name = N, attributes = Attrs, content = TC}, FR) when N =:= FunderIdElem ->
            FR#imo_funding_reference{
                funder_identifier = extract_text(TC),
                funder_identifier_type = get_attr_value(funderIdentifierType, Attrs),
                funder_scheme_uri = get_attr_value(schemeURI, Attrs)
            };
        (#xmlElement{name = N, attributes = Attrs, content = TC}, FR) when N =:= AwardNumElem ->
            FR#imo_funding_reference{
                award_number = extract_text(TC),
                award_uri = get_attr_value(awardURI, Attrs)
            };
        (#xmlElement{name = N, content = TC}, FR) when N =:= AwardTitleElem ->
            FR#imo_funding_reference{award_title = extract_text(TC)};
        (_, FR) ->
            FR
    end, #imo_funding_reference{funder_name = <<>>}, Children).


%%%===================================================================
%%% GeoLocation parsing (DataCite-only)
%%%===================================================================

%% @private
-spec handle_geo_locations([term()], #imo_record{}) -> #imo_record{}.
handle_geo_locations(Children, Imo) ->
    Imo#imo_record{geo_locations = lists:foldl(fun
        (#xmlElement{name = geoLocation, content = GeoChildren}, Acc) ->
            case parse_geo_location(GeoChildren) of
                Geo when Geo =:= #imo_geo_location{} -> Acc;
                Geo -> [Geo | Acc]
            end;
        (_, Acc) -> Acc
    end, Imo#imo_record.geo_locations, Children)}.

%% @private
-spec parse_geo_location([term()]) -> #imo_geo_location{}.
parse_geo_location(Children) ->
    lists:foldl(fun
        (#xmlElement{name = geoLocationPlace, content = TC}, Geo) ->
            case extract_text(TC) of
                <<>> -> Geo;
                V    -> Geo#imo_geo_location{place = V}
            end;
        (#xmlElement{name = geoLocationPoint, content = PointChildren}, Geo) ->
            Geo#imo_geo_location{point = parse_geo_point(PointChildren)};
        (#xmlElement{name = geoLocationBox, content = BoxChildren}, Geo) ->
            Geo#imo_geo_location{box = parse_geo_box(BoxChildren)};
        (#xmlElement{name = geoLocationPolygon, content = PolyChildren}, Geo) ->
            Points = lists:foldl(fun
                (#xmlElement{name = polygonPoint, content = PPChildren}, Acc) ->
                    case parse_geo_point(PPChildren) of
                        undefined -> Acc;
                        P -> [P | Acc]
                    end;
                (_, Acc) -> Acc
            end, [], PolyChildren),
            Geo#imo_geo_location{polygon = Points};
        (_, Geo) ->
            Geo
    end, #imo_geo_location{}, Children).

%% @private - parses <pointLatitude> and <pointLongitude> children
-spec parse_geo_point([term()]) -> undefined | {float(), float()}.
parse_geo_point(Children) ->
    Lat = extract_named_float(pointLatitude, Children),
    Lon = extract_named_float(pointLongitude, Children),
    case {Lat, Lon} of
        {undefined, _} -> undefined;
        {_, undefined} -> undefined;
        {L, G} -> {L, G}
    end.

%% @private - parses bounding box coordinates
-spec parse_geo_box([term()]) -> undefined | {float(), float(), float(), float()}.
parse_geo_box(Children) ->
    W = extract_named_float(westBoundLongitude, Children),
    E = extract_named_float(eastBoundLongitude, Children),
    S = extract_named_float(southBoundLatitude, Children),
    N = extract_named_float(northBoundLatitude, Children),
    case {W, E, S, N} of
        {undefined, _, _, _} -> undefined;
        {_, undefined, _, _} -> undefined;
        {_, _, undefined, _} -> undefined;
        {_, _, _, undefined} -> undefined;
        _ -> {W, E, S, N}
    end.

%% @private
-spec extract_named_float(atom(), [term()]) -> undefined | float().
extract_named_float(Name, Children) ->
    case lists:keyfind(Name, #xmlElement.name, Children) of
        #xmlElement{content = TC} ->
            case extract_text(TC) of
                <<>> -> undefined;
                Bin  ->
                    try binary_to_float(Bin)
                    catch _:_ ->
                        try float(binary_to_integer(Bin))
                        catch _:_ -> undefined
                        end
                    end
            end;
        false -> undefined
    end.

